#!/usr/bin/env bash
set -euo pipefail

ROLE="${1:?Usage: configure_agent_dx_cluster.sh head|worker}"
ADX_ROOT="${ADX_ROOT:?Set ADX_ROOT to the local installation directory}"
ADX_HEAD_IP="${ADX_HEAD_IP:?Set ADX_HEAD_IP}"
ADX_NODE_IP="${ADX_NODE_IP:?Set ADX_NODE_IP}"
PASSWORD_FILE="$ADX_ROOT/install/config/secrets/cluster-redis-password"
CONFIG="$ADX_ROOT/install/config/deployment.yaml"
PASSWORD="$(cat "$PASSWORD_FILE")"
PROFILE=node
if [[ "$ROLE" == head ]]; then
    PROFILE=standalone
fi

umask 077
cat > "$CONFIG.new" <<YAML
schema_version: 1
profile: $PROFILE
internal_security: network
redis_url: redis://:$PASSWORD@$ADX_HEAD_IP:6379/
namespace: adx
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
YAML

if [[ "$ROLE" == head ]]; then
    cat >> "$CONFIG.new" <<YAML
ingress_http_listen: $ADX_HEAD_IP:8080
unauthenticated_tenant: hzk
service_overrides:
  redis:
    config:
      bind: $ADX_HEAD_IP
      data_dir: $ADX_ROOT/install/data/redis
      password_file: $PASSWORD_FILE
  coordinator:
    config:
      listen: $ADX_HEAD_IP:19000
      advertised_address: http://$ADX_HEAD_IP:19000
      placement: spread
  ingress:
    env:
      ADX_DATA_PLANE_INGRESS_ALLOWED_CLIENT_CIDRS: 192.168.0.0/24,127.0.0.1/32
YAML
else
    echo "service_overrides:" >> "$CONFIG.new"
fi

cat >> "$CONFIG.new" <<YAML
  adxlet:
    config:
      node_id: worker-${ADX_NODE_IP##*.}
      listen: $ADX_NODE_IP:19001
      advertised_address: $ADX_NODE_IP:19001
      proxy_address: $ADX_NODE_IP:19002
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
      ADX_DATA_PLANE_RELAY_BIND: $ADX_NODE_IP:19002
      ADX_DATA_PLANE_RELAY_ADVERTISE_ADDRESS: $ADX_NODE_IP:19002
      ADX_DATA_PLANE_ALLOWED_INGRESS_CIDRS: $ADX_HEAD_IP/32,127.0.0.1/32
      ADX_DATA_PLANE_ALLOWED_TARGET_CIDRS: 10.88.0.0/22
YAML

mv "$CONFIG.new" "$CONFIG.cluster.yaml"
"$ADX_ROOT/bin/adxctl" -c "$CONFIG.cluster.yaml" validate
mv "$CONFIG.cluster.yaml" "$CONFIG"

cat > "$ADX_ROOT/agent_dx.env" <<ENV
export ADX_ROLE=$ROLE
export ADX_REGISTRY=$ADX_HEAD_IP:15000
export ADX_SERVER_ADDRESS=$ADX_HEAD_IP:8080
export ADX_GATEWAY_ADDRESS=$ADX_HEAD_IP:8080
export ADX_TOKEN=local
export ADX_TLS=0
export ADX_TLS_VERIFY=0
export ADX_GATEWAY_TLS=0
export ADX_TUNNEL_SSL_VERIFY=0
ENV
if [[ "$ROLE" == head ]]; then
    sed -i "s/addr: .*/addr: $ADX_HEAD_IP:15000/" "$ADX_ROOT/registry-config.yaml"
fi
