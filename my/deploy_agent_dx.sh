#!/usr/bin/env bash
set -euo pipefail

MY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$MY_DIR/../.." && pwd)"
ADX_SOURCE="$ROOT/agent-dx"
ADX_ROOT="${ADX_ROOT:-$ROOT/data/agent-dx}"
ADX_DOWNLOAD_DIR="${ADX_DOWNLOAD_DIR:-$ROOT/data/agent-dx-downloads}"
ADX_ROOT="$(realpath -m "$ADX_ROOT")"
ADX_DOWNLOAD_DIR="$(realpath -m "$ADX_DOWNLOAD_DIR")"
ADX_REGISTRY="${ADX_REGISTRY:-127.0.0.1:15000}"
ADX_RUNTIME_ROOT="${ADX_RUNTIME_ROOT:-/run/hzk-officebench-adx/root}"
ADX_ARCH="${ADX_ARCH:-arm64}"
ADX_TARGET="${ADX_TARGET:-aarch64-unknown-linux-gnu}"
GVISOR_SHA="${GVISOR_SHA:-4a8d5ec86c1e7ced8aee8960362aa53897c69dfc19e14518dce4aba78fc95e1b}"
ADX_RELEASE_MANIFEST_URL="${ADX_RELEASE_MANIFEST_URL:-https://agent-dx.obs.cn-southwest-2.myhuaweicloud.com/adx/daily/master/linux/$ADX_ARCH/manifest.json}"

download() {
    local url="$1" name="$2" checksum="${3:-}"
    mkdir -p "$ADX_DOWNLOAD_DIR"
    if [[ ! -f "$ADX_DOWNLOAD_DIR/$name" ]]; then
        curl -fL --retry 3 "$url" -o "$ADX_DOWNLOAD_DIR/$name.part"
        mv "$ADX_DOWNLOAD_DIR/$name.part" "$ADX_DOWNLOAD_DIR/$name"
    fi
    if [[ -n "$checksum" ]]; then
        printf '%s  %s\n' "$checksum" "$ADX_DOWNLOAD_DIR/$name" | sha256sum -c -
    fi
}

download_release() {
    download "$ADX_RELEASE_MANIFEST_URL" manifest.json
    local url checksum
    read -r url checksum < <(python3 -c '
import json, sys
manifest = json.load(open(sys.argv[1]))
artifact = next(item for item in manifest["artifacts"] if item["name"] == "adx-release.tar.gz")
print(artifact["url"], artifact["sha256"])
' "$ADX_DOWNLOAD_DIR/manifest.json")
    download "$url" adx-release.tar.gz "$checksum"

    read -r url checksum < <(python3 -c '
import json, sys
artifact = json.load(open(sys.argv[1]))["artifacts"][sys.argv[2]]
print(artifact["url"], artifact["sha256"])
' "$ADX_SOURCE/third_party/sandboxd/artifacts.json" "$ADX_TARGET")
    download "$url" backend-$ADX_ARCH.tar.gz "$checksum"

    local gvisor_sha="$GVISOR_SHA"
    download "https://agent-dx.obs.cn-southwest-2.myhuaweicloud.com/adx/release/gvisor/release-20261012.0-akernel.4/linux/$ADX_ARCH/$gvisor_sha/gvisor-$ADX_ARCH.tar.bz2" \
        gvisor-$ADX_ARCH.tar.bz2 "$gvisor_sha"
    download "https://github.com/distribution/distribution/releases/download/v3.0.0/registry_3.0.0_linux_$ADX_ARCH.tar.gz" registry-$ADX_ARCH.tar.gz
}

deploy() {
    if [[ -d "$ADX_ROOT" && -n "$(ls -A "$ADX_ROOT")" ]]; then
        echo "Agent DX deployment directory is not empty: $ADX_ROOT"
        return
    fi

    download_release
    mkdir -p "$ADX_ROOT"/{release,backend,registry-bin,sandboxd-config,sandboxd-state,registry-data,bin}
    tar -xzf "$ADX_DOWNLOAD_DIR/adx-release.tar.gz" -C "$ADX_ROOT/release"
    cmp "$ADX_ROOT/release/third_party/sandboxd/source.json" "$ADX_SOURCE/third_party/sandboxd/source.json"
    tar -xzf "$ADX_DOWNLOAD_DIR/backend-$ADX_ARCH.tar.gz" -C "$ADX_ROOT/backend"
    tar -xjf "$ADX_DOWNLOAD_DIR/gvisor-$ADX_ARCH.tar.bz2" -C "$ADX_ROOT/backend"
    tar -xzf "$ADX_DOWNLOAD_DIR/registry-$ADX_ARCH.tar.gz" -C "$ADX_ROOT/registry-bin"
    "$ADX_ROOT/release/install.sh" --prefix "$ADX_ROOT/install" --bin-dir "$ADX_ROOT/bin"

    # Reuse the upstream sandboxd defaults with paths relative to this installation.
    local sandboxd_defaults="$ADX_SOURCE/build/release/sandboxd"
    sed -e "s|/var/lib/adx-sandboxd/root|$ADX_RUNTIME_ROOT|g" \
        -e "s|/var/lib/adx-sandboxd|$ADX_ROOT/sandboxd-state|g" \
        -e "s|/opt/adx/current/runtime/sandboxd|$ADX_ROOT/backend|g" \
        -e "s|/etc/adx/sandboxd|$ADX_ROOT/sandboxd-config|g" \
        "$sandboxd_defaults/sandboxd.toml" >"$ADX_ROOT/sandboxd-config/sandboxd.toml"
    cp "$sandboxd_defaults"/*.json "$ADX_ROOT/sandboxd-config/"

    cat >"$ADX_ROOT/registry-config.yaml" <<YAML
version: 0.1
log:
  level: info
storage:
  filesystem:
    rootdirectory: $ADX_ROOT/registry-data
http:
  addr: $ADX_REGISTRY
YAML

    cat >"$ADX_ROOT/agent_dx.env" <<'ENV'
export ADX_SERVER_ADDRESS=127.0.0.1:8080
export ADX_GATEWAY_ADDRESS=127.0.0.1:8080
export ADX_TOKEN=local
export ADX_TLS=0
export ADX_TLS_VERIFY=0
export ADX_GATEWAY_TLS=0
export ADX_TUNNEL_SSL_VERIFY=0
ENV
    chmod 600 "$ADX_ROOT/agent_dx.env"

    local config="$ADX_ROOT/install/config/deployment.yaml"
    "$ADX_ROOT/bin/adxctl" -c "$config" config init --compact
    cat >>"$config" <<YAML
internal_security: network
ingress_http_listen: 127.0.0.1:8080
unauthenticated_tenant: hzk
package_dir: $ADX_ROOT/install/current
state_dir: $ADX_ROOT/install/run/control
runtime_profile:
  rootfs:
    runtime_class: runsc
    type: local
    path: $ADX_ROOT/install/current/runtime/adx-runtime-rootfs.img
    readonly: false
  bootstrap:
    type: erofs
    root: $ADX_ROOT/install/current/runtime/adx-runtime-rootfs.img
    target: /__adx
    entrypoint:
      - /__adx/usr/local/bin/adx-execd
    image_process_config: /etc/adx-image-process.json
  env:
    PATH: /usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
service_overrides:
  redis:
    config:
      data_dir: $ADX_ROOT/install/data/redis
  adxlet:
    config:
      sandboxd_socket: $ADX_ROOT/sandboxd-state/sandboxd.sock
      proxy_socket: $ADX_ROOT/install/run/node/route.sock
      runtime_logs:
        directory: $ADX_ROOT/install/run/control/logs/runtime
      runtime_control:
        listen: 10.88.0.1:19003
        advertised_address: http://10.88.0.1:19003
        key_file: $ADX_ROOT/install/data/runtime-control-key
      checkpoint_dir: $ADX_ROOT/install/data/checkpoints
      resource_source:
        kind: auto
        disk_path: $ADX_ROOT/install/data
      degradation_journal: $ADX_ROOT/install/data/degraded/results.sqlite
    env:
      ADX_DATA_PLANE_RELAY_ACTIVITY_UDS_DIR: $ADX_ROOT/install/run/node
      ADX_DATA_PLANE_ALLOWED_TARGET_CIDRS: 10.88.0.0/22
YAML
    "$ADX_ROOT/bin/adxctl" -c "$config" validate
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

start() {
    if [[ ! -x "$ADX_ROOT/bin/adxctl" || ! -f "$ADX_ROOT/install/config/deployment.yaml" ]]; then
        echo "Agent DX is not deployed: run $0 deploy first." >&2
        return 1
    fi
    source "$ADX_ROOT/agent_dx.env"
    if [[ "${ADX_ROLE:-standalone}" != worker ]] && ! curl -fsS --max-time 2 "http://$ADX_REGISTRY/v2/" >/dev/null 2>&1; then
        nohup "$ADX_ROOT/registry-bin/registry" serve "$ADX_ROOT/registry-config.yaml" >"$ADX_ROOT/registry.log" 2>&1 </dev/null &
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

stop_service() {
    local pid_file="$1" executable="$2" pid
    if [[ -f "$pid_file" ]]; then
        read -r pid <"$pid_file"
        if [[ "$(readlink -f "/proc/$pid/exe" 2>/dev/null || true)" == "$executable" ]]; then
            kill "$pid" 2>/dev/null || true
            for i in $(seq 1 50); do
                if [[ "$(readlink -f "/proc/$pid/exe" 2>/dev/null || true)" != "$executable" ]]; then
                    break
                fi
                sleep 0.2
            done
            if [[ "$(readlink -f "/proc/$pid/exe" 2>/dev/null || true)" == "$executable" ]]; then
                echo "Service did not stop: $executable" >&2
                return 1
            fi
        fi
        rm -f "$pid_file"
    fi
}

stop() {
    if [[ -x "$ADX_ROOT/bin/adxctl" && -f "$ADX_ROOT/install/config/deployment.yaml" ]] && \
       "$ADX_ROOT/bin/adxctl" -c "$ADX_ROOT/install/config/deployment.yaml" status >/dev/null 2>&1; then
        "$ADX_ROOT/bin/adxctl" -c "$ADX_ROOT/install/config/deployment.yaml" stop "$@"
    fi
    stop_service "$ADX_ROOT/sandboxd.pid" "$ADX_ROOT/backend/sandboxd"
    stop_service "$ADX_ROOT/registry.pid" "$ADX_ROOT/registry-bin/registry"
}

clear() {
    [[ -d "$ADX_ROOT" ]] || return 0
    [[ -n "$(ls -A "$ADX_ROOT")" ]] || return 0
    if [[ ! -d "$ADX_ROOT/release" || ! -d "$ADX_ROOT/backend" || ! -d "$ADX_ROOT/sandboxd-state" ]]; then
        echo "Not an Agent DX deployment directory: $ADX_ROOT" >&2
        return 1
    fi

    stop --mode drain
    # Unmount cached sandbox image layers before deleting their backing files.
    while IFS= read -r mount; do
        umount -- "$mount"
    done < <(findmnt -rn -o TARGET | awk -v root="$ADX_ROOT" 'index($0, root "/") == 1' | sort -r)

    find "$ADX_ROOT" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
    echo "Cleared Agent DX deployment and registry: $ADX_ROOT"
}

case "${1:-}" in
    deploy) deploy ;;
    start) start ;;
    stop) stop ;;
    clear) clear ;;
    *) echo "Usage: $0 {deploy|start|stop|clear}" >&2; exit 2 ;;
esac
