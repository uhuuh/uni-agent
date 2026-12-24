# Agent DX 双机容器化部署（ARM64）

适用于两台 aarch64 Linux 服务器，尤其是宿主系统用户态库较旧的情况。Agent DX 服务独立于训练容器运行，两个节点使用同一套发布包与镜像。

## 1. 部署拓扑

| 组件 | 114（192.168.0.120） | 126（192.168.0.51） |
| --- | --- | --- |
| Redis、Coordinator、API Server + Ingress | 是 | |
| adxlet + Relay | 是 | 是 |
| sandboxd + runsc | 是 | 是 |
| 镜像 Registry | 是 | |

训练容器通过 SDK 访问 192.168.0.120:8080。sandboxd 在各自的 Agent DX 特权容器中调用 runsc 创建沙箱。每台机器的 Agent DX 数据、socket、镜像缓存和运行时目录使用本地磁盘。

## 2. 检查两台机器

分别执行以下命令。

```bash
uname -m
uname -r
getconf GNU_LIBC_VERSION
docker version
grep -E 'erofs|overlay' /proc/filesystems
stat -fc %T /sys/fs/cgroup
sudo modprobe br_netfilter
sysctl net.bridge.bridge-nf-call-iptables
```

应确认架构为 aarch64，overlayfs、cgroup、挂载及 bridge netfilter 可用。选择 EROFS 模式时还要确认 loop 设备和实际 EROFS 挂载可用。必要时按官方文档设置 bridge netfilter。

Docker 可以提供新版 glibc 和用户态工具，宿主机内核功能仍由宿主机提供。如果缺少 EROFS，参考第 7 节；如果内核基本隔离功能不足，则使用较新内核的虚拟机或独立沙箱节点。

## 3. 构建同一个 ARM64 镜像

这里构建的是 Ubuntu 24.04 基础运行镜像，包含系统工具和运行库。Agent DX、sandboxd、gVisor 和 Registry 的发布包由第 5 节的容器内安装脚本下载并解包。构建时补装脚本解包 gVisor 所需的 bzip2。

在能够访问 Agent DX 源码与镜像源的机器执行：

```bash
ROOT=/home/hzk/model-rsi-1218
cd "$ROOT/agent-dx"

{
    git show HEAD:build/images/Dockerfile.e2e-runtime
    printf '\nRUN apt-get update && apt-get install -y --no-install-recommends bzip2 && rm -rf /var/lib/apt/lists/*\n'
} | \
    docker build --platform linux/arm64 \
    --build-arg BASE=ubuntu:24.04 \
    -t agent-dx-runtime:arm64 -
```

通过私有镜像仓库或 docker save/load 将同一个镜像分发到另一台机器。当前环境的 Agent DX ARM64 release、sandboxd backend 和 gVisor 发布包由 my/deploy_agent_dx.sh 下载、校验并安装；两个节点应使用同一版本的制品与 release manifest。

## 4. 启动 Agent DX 服务容器

两台机器分别执行。示例使用独立本地数据目录 /data/agent-dx-container，避免将 sandboxd 状态放到 NFS。

```bash
ROOT=/home/hzk/model-rsi-1218
ADX_ROOT=/data/agent-dx-container

mkdir -p "$ADX_ROOT" /data/agent-dx-downloads

docker run -d --name agent-dx \
    --privileged --network host --cgroupns private \
    -v "$ROOT:$ROOT:ro" \
    -v "$ADX_ROOT:$ADX_ROOT" \
    -v /data/agent-dx-downloads:/data/agent-dx-downloads \
    -e ADX_ROOT="$ADX_ROOT" \
    -e ADX_DOWNLOAD_DIR=/data/agent-dx-downloads \
    -e ADX_ARCH=arm64 \
    -e ADX_TARGET=aarch64-unknown-linux-gnu \
    agent-dx-runtime:arm64 sleep infinity
```

挂载分三类。

| 宿主机目录 | 容器用途 |
| --- | --- |
| `$ROOT` | 只读提供部署脚本、Agent DX 发布包清单和 sandboxd 配置模板 |
| `$ADX_ROOT` | 保存容器内安装的二进制和运行状态 |
| `/data/agent-dx-downloads` | 缓存发布包，可事先填充供离线部署 |

宿主机需要 Docker 和第 2 节的内核能力。Agent DX 组件在容器内安装。

本例以官方 privileged Node Pod 为依据，普通 Docker 的 cgroup namespace、设备和挂载权限须与宿主内核匹配。若已有宿主机 Agent DX 正在使用相同端口，迁移时先排空并停止旧集群，避免两个 sandboxd、Redis、Registry 或 API Server 同时占用同一资源。两个节点的数据目录必须各自独立。

## 5. 安装并配置两个节点

两台机器先在容器内安装相同版本：

```bash
ROOT=/home/hzk/model-rsi-1218
docker exec agent-dx bash "$ROOT/uni-agent/my/deploy_agent_dx.sh" deploy
```

现有 configure_agent_dx_cluster.sh 使用共享 Redis 密码文件。首次在 114 的本地安装目录生成密码，安全复制同一文件到 126 的相同路径，并保持文件权限为 0600。

```bash
docker exec agent-dx bash -ec '
    install -d -m 0700 "$ADX_ROOT/install/config/secrets"
    umask 077
    openssl rand -hex 32 > "$ADX_ROOT/install/config/secrets/cluster-redis-password"
'
```

114 配置主节点：

```bash
docker exec -e ADX_HEAD_IP=192.168.0.120 -e ADX_NODE_IP=192.168.0.120 \
    agent-dx bash "$ROOT/uni-agent/my/configure_agent_dx_cluster.sh" head
```

126 配置工作节点：

```bash
docker exec -e ADX_HEAD_IP=192.168.0.120 -e ADX_NODE_IP=192.168.0.51 \
    agent-dx bash "$ROOT/uni-agent/my/configure_agent_dx_cluster.sh" worker
```

主节点使用 standalone profile，工作节点使用 node profile。Redis URL、namespace、内部通信模式保持一致，各节点 node_id、控制地址和 Relay 地址唯一。当前脚本的内网简化配置仅适用于可信私有网络；其他场景使用官方 mTLS 与租户 API key 配置。

## 6. 启动和验证

先在 114，再在 126 执行：

```bash
docker exec agent-dx bash "$ROOT/uni-agent/my/deploy_agent_dx.sh" start

docker exec agent-dx \
    /data/agent-dx-container/bin/adxctl \
    -c /data/agent-dx-container/install/config/deployment.yaml status
```

容器重启后重新执行 start 命令启动服务。确认两台机器均注册并能创建沙箱：

```bash
curl -fsS http://192.168.0.120:8080/healthz
curl -fsS http://192.168.0.120:8080/api/environment/v1/resources
curl -fsS http://192.168.0.120:15000/v2/
```

复用现有 OfficeBench 和 Jiuwenswarm 镜像构建脚本将业务镜像推送到主节点 Registry。使用 release 中的 SDK wheel 在两个训练容器内安装相同版本 SDK，并进行真实的创建 Environment、执行命令、删除 Environment 验证，分别覆盖两个 worker 节点。

训练容器使用同一 API 地址：

```bash
export ADX_SERVER_ADDRESS=192.168.0.120:8080
export ADX_GATEWAY_ADDRESS=192.168.0.120:8080
```

正式迁移完成后，my/run.sh 中原本运行在宿主机的 deploy_agent_dx.sh 调用应切换到 agent-dx 容器。训练容器可以通过挂载或复制 SDK wheel 获取依赖。

## 7. 老内核缺少 EROFS 时

现有部署脚本使用本地 EROFS rootfs/bootstrap。若内核不支持 EROFS，需使用支持 OCI runtime profile 的 Agent DX release，构建包含 runtime 与 Execd 的 ARM64 OCI 镜像，并使用同一个不可变的镜像 digest 配置 API Server 与所有节点。

```yaml
runtime_profile:
  rootfs:
    runtime_class: runsc
    type: image
    image: registry.example/adx-runtime@sha256:<实际摘要>
    readonly: false
  bootstrap:
    type: image
    image: registry.example/adx-runtime@sha256:<实际摘要>
    target: /__adx
    entrypoint:
      - /__adx/usr/local/bin/adx-execd
    image_process_config: /etc/adx-image-process.json
```

替换配置中的真实镜像地址与摘要，并按对应 release 验证所选 runtime class 与 bootstrap 的组合。OCI 模式可以避免 EROFS 依赖，仍需满足 sandboxd 的镜像、网络、cgroup 和内核运行要求。当前仓库脚本还未实现 OCI 配置切换。

## 参考

- [adxctl 多机部署](https://github.com/openJiuwen-ai/agent-dx/blob/master/docs/deployment/adxctl.md)
- [sandboxd 部署前置条件](https://github.com/openJiuwen-ai/agent-dx/blob/master/docs/deployment/standalone.md)
- [官方 Helm 部署](https://github.com/openJiuwen-ai/agent-dx/blob/master/docs/deployment/helm-quickstart.md)
- [官方 Node 容器模板](https://github.com/openJiuwen-ai/agent-dx/blob/master/deploy/helm/templates/node/adx-node.yaml)
- [EROFS 与 OCI Runtime](https://github.com/openJiuwen-ai/agent-dx/blob/master/docs/deployment/runtime-environment.md)

状态：本文件描述容器化迁移方案，尚未在 114 和 126 上执行容器化切换。现有主机部署和训练任务继续使用原配置。
