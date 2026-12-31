#!/usr/bin/env bash

load_agent_dx_client() {
    local registry_override="${REGISTRY:-${ADX_REGISTRY:-}}"
    local gateway_override="${ADX_GATEWAY_ADDRESS:-}"
    if [[ -z "${ADX_ENV_FILE:-}" ]]; then
        ADX_ENV_FILE="${ADX_ROOT:-/var/lib/officebench-agent-dx}/agent_dx.env"
        if [[ ! -f "$ADX_ENV_FILE" ]]; then
            ADX_ENV_FILE="$REPO_ROOT/../data/agent-dx/agent_dx.env"
        fi
    fi
    if [[ -z "${ADX_SERVER_ADDRESS:-}" && -f "$ADX_ENV_FILE" ]]; then
        source "$ADX_ENV_FILE"
    fi

    export ADX_SERVER_ADDRESS="${ADX_SERVER_ADDRESS:-127.0.0.1:8080}"
    export ADX_REGISTRY="${registry_override:-${ADX_REGISTRY:-127.0.0.1:15000}}"
    export ADX_GATEWAY_ADDRESS="${gateway_override:-${ADX_GATEWAY_ADDRESS:-}}"
    if [[ "$ADX_SERVER_ADDRESS" == 127.0.0.1:8080 ]]; then
        export ADX_TOKEN="${ADX_TOKEN:-local}" ADX_TLS="${ADX_TLS:-0}"
        export ADX_TLS_VERIFY="${ADX_TLS_VERIFY:-0}" ADX_GATEWAY_TLS="${ADX_GATEWAY_TLS:-0}"
        export ADX_TUNNEL_SSL_VERIFY="${ADX_TUNNEL_SSL_VERIFY:-0}"
    fi
}

ADX_CLIENT_VARS=(ADX_SERVER_ADDRESS ADX_GATEWAY_ADDRESS ADX_TOKEN ADX_TLS ADX_TLS_VERIFY
    ADX_GATEWAY_TLS ADX_TUNNEL_SSL_VERIFY ADX_REGISTRY)

officebench_adx_ready() {
    local scheme=http
    if [[ "${ADX_TLS:-0}" == 1 || "${ADX_TLS:-0}" == true ]]; then
        scheme=https
    fi
    curl -fsS --max-time 5 "$scheme://$ADX_SERVER_ADDRESS/healthz" >/dev/null
}

wait_http() {
    local url="$1"
    for i in $(seq 1 60); do
        if curl -fsS --max-time 1 "$url" >/dev/null 2>&1; then
            return
        fi
        sleep 1
    done
    echo "Service did not become ready: $url" >&2
    return 1
}

start_services() {
    if [[ ! -x "$ADX_ROOT/bin/adxctl" || ! -f "$ADX_ROOT/install/config/deployment.yaml" ]]; then
        echo "Agent DX is not deployed: complete the container installation first." >&2
        return 1
    fi
    source "$ADX_ROOT/agent_dx.env"
    if [[ "${ADX_ROLE:-standalone}" != worker ]] && ! curl -fsS --max-time 2 "http://$ADX_REGISTRY/v2/" >/dev/null 2>&1; then
        nohup docker-registry serve "$ADX_ROOT/registry-config.yaml" >"$ADX_ROOT/registry.log" 2>&1 </dev/null &
        echo $! >"$ADX_ROOT/registry.pid"
    fi
    wait_http "http://$ADX_REGISTRY/v2/"

    install -d -m 700 "$ADX_RUNTIME_ROOT"
    if ! "$ADX_ROOT/backend/sbox" -a "$ADX_ROOT/sandboxd-state/sandboxd.sock" list >/dev/null 2>&1; then
        PATH="$ADX_ROOT/backend:$PATH" nohup "$ADX_ROOT/backend/sandboxd" \
            --root "$ADX_ROOT/sandboxd-state" --config "$ADX_ROOT/sandboxd-config/sandboxd.toml" \
            --socket "$ADX_ROOT/sandboxd-state/sandboxd.sock" --http-address 127.0.0.1:23099 \
            --log-file "$ADX_ROOT/sandboxd-state/sandboxd.log" >"$ADX_ROOT/sandboxd-supervisor.log" 2>&1 </dev/null &
        echo $! >"$ADX_ROOT/sandboxd.pid"
    fi

    if ! "$ADX_ROOT/bin/adxctl" -c "$ADX_ROOT/install/config/deployment.yaml" status >/dev/null 2>&1; then
        nohup "$ADX_ROOT/bin/adxctl" -c "$ADX_ROOT/install/config/deployment.yaml" run >"$ADX_ROOT/adx-supervisor.log" 2>&1 </dev/null &
    fi
    wait_http "http://$ADX_SERVER_ADDRESS/healthz"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -euo pipefail
    MY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    source "$MY_DIR/config.sh"

    case "${1:-start}" in
        start)
            docker start "$ADX_CONTAINER" >/dev/null
            exec docker exec -e ADX_ROOT -e ADX_RUNTIME_ROOT "$ADX_CONTAINER" \
                bash "$MY_DIR/agent_dx/run.sh" inside
            ;;
        inside) start_services ;;
        stop) exec docker stop "$ADX_CONTAINER" ;;
        *) echo "Usage: bash my/agent_dx/run.sh [start|stop]" >&2; exit 2 ;;
    esac
fi
