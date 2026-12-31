# OfficeBench 与 Agent DX 启动

将 OfficeBench 和 Agent DX 源码分别放在 `my/dep/OfficeBench` 和 `my/dep/agent-dx`。建议使用 OfficeBench `b978b808` 和 Agent DX `90ab531b`。初始化 veRL 子模块：

```bash
git submodule update --init --recursive
```

模型权重、镜像、发布包和凭据由制品库或本地缓存提供。模型由用户提前准备，路径通过 `my/config.sh` 的 `MODEL_PATH` 指定。训练容器使用原始 Ascend 镜像，`my/install.sh` 安装训练侧 Python 依赖。新机器仍需安装匹配的 Ascend 驱动。

## 配置和脚本

`my/config.sh` 集中管理主机 IP、NPU 卡号、服务端口和容器镜像和 Agent DX 环境变量，包括客户端配置路径 `ADX_ENV_FILE`。环境变量可覆盖文件里的默认值。训练超参仍由 `examples/jiuwenswarm_officebench_task/train.yaml` 管理，任务镜像标签和 prompt 在同目录的 `task_config.yaml` 中。Agent DX 的连接凭据从部署生成的客户端配置读取。

| 路径 | 用途 |
| --- | --- |
| `config.sh` | 训练启动和 Agent DX 部署共用的站点配置 |
| `install.sh` | 初始化依赖，准备 Agent DX、镜像、训练容器和监控 |
| `run.sh` | 检查服务、生成数据、启动 Ray 和训练 |
| `agent_dx/install.sh` | 准备服务、镜像与训练容器内的 SDK |
| `agent_dx/run.sh` | 启停已安装的 Agent DX 服务 |
| `script/parse_rollout.py` | 将 rollout JSONL 拆成逐条可读的 Markdown 和索引，供离线排查 |
| `dep/OfficeBench/`、`dep/agent-dx/` | 本地准备的上游源码 |
| `agent_dx/README.md` | 单机和双机部署、启动及验收说明 |

## Agent DX 容器

在仓库根目录第一次执行：

```bash
bash my/agent_dx/install.sh
```

脚本使用本地 Agent DX 源码中的 Ubuntu 24.04 Dockerfile，部署命令和服务均在独立容器内执行。默认数据目录为宿主机本地的 `/var/lib/officebench-agent-dx`，SDK 导出到仓库同级的 `data/agent-dx-sdk`。重跑脚本复用现有容器和安装，`bash my/agent_dx/run.sh stop` 停止容器并保留状态，再执行 `bash my/agent_dx/run.sh` 启动。

宿主机的 glibc 版本不参与 Agent DX 用户态依赖解析。宿主机仍需运行 Docker，并提供 cgroup、命名空间、挂载、loop 设备、overlayfs、EROFS 和容器网络所需的内核功能。当前部署配置使用 EROFS。缺少该内核功能时，需要启用内核支持，或单独迁移到上游支持的 OCI runtime profile。

默认从 Agent DX 官方 nightly manifest 获取对应架构的发布包，校验包摘要，并核对其 sandboxd 源码描述与本地 Agent DX 源码一致。sandboxd 和 runsc 使用本地 Agent DX 源码中的上游校验信息。要复现已部署的版本，设置 `ADX_RELEASE_MANIFEST_URL` 和 `ADX_RELEASE_SHA256` 指向已验证的发布制品。双机使用相同版本的发布包，异架构时分别使用对应架构的发布制品。每台机器的 `ADX_ROOT` 与沙箱状态应使用本地磁盘。

## 单机训练

默认单机环境可从仓库根目录准备：

```bash
bash my/install.sh
```

这一步按需初始化子模块、部署本机 Agent DX、构建并发布缺失的 Bench 和 Agent 镜像、准备 Ascend 训练容器及 SDK、准备本地 RL Insight。机器需要预装 Docker 和匹配的 Ascend 驱动，并能访问所需制品。已有 Agent DX、镜像和监控可复用，远程 Registry 的镜像由该部署方准备。首次使用自定义模型或任务镜像时，先提供 YAML 所引用的权重和镜像。

```bash
bash my/prepare.sh
bash my/run.sh
```

`prepare.sh` 启动 Ray。`run.sh` 在本次实验目录生成 OfficeBench Parquet，然后按同一份 `RAY_NODES` 配置连接集群并启动训练。主机 IP、NPU 卡号及常用端口在 `my/config.sh`。在 `RAY_NODES` 中用空格或换行分隔各项，每项填写 `IP:卡号列表`，首行为 head，单机可使用 `auto` 作为 IP。要复用其他主机上的 Agent DX，用 `ADX_ENV_FILE` 指向其客户端配置。SDK 可通过 `ADX_SDK_WHEEL` 指定。完整镜像引用可写入 `task_config.yaml`。

## 两台机器

Agent DX 部署和训练拓扑可以分别选择。双机训练只需要一套可从两端访问的 Agent DX。冷启动默认在训练 head 上部署沙箱服务。若两台机器都要承担沙箱，先在 head 部署：

```bash
ADX_HEAD_IP="$HEAD_IP" ADX_NODE_IP="$HEAD_IP" \
ADX_CLIENT_CIDRS="$HEAD_IP/32,$WORKER_IP/32" \
bash my/agent_dx/install.sh head
```

将 head 生成的 `/var/lib/officebench-agent-dx/install/config/secrets/cluster-redis-password` 安全复制到 worker 的同一路径，权限保持为 0600。随后在 worker 执行：

```bash
ADX_HEAD_IP="$HEAD_IP" ADX_NODE_IP="$WORKER_IP" \
bash my/agent_dx/install.sh worker
```

head 和 worker 默认使用不同的沙箱地址池，可用 `ADX_SANDBOX_IP_RANGE` 避开现场网络。Registry 运行在 head，允许两台机器访问。默认内网配置使用 HTTP，仅用于受信网络。可通过 head 的本地回环地址发布镜像；经过内网地址发布到 HTTP registry 时，Docker daemon 也需要信任该地址。

多机训练时，所有机器需要以相同路径访问共享仓库、模型和实验目录，并配置从训练 head 到各 worker 的免密 SSH。然后从 head 启动：

```bash
# 设置 RAY_NODES、ADX_ENV_FILE 和 RL_INSIGHT_SERVER_URL
bash my/install.sh
bash my/prepare.sh
bash my/run.sh
```

所有训练主机需要互通。启动脚本通过 SSH 标准输入将 Agent DX 客户端环境变量传给 worker。Ascend 集体通信的网卡默认从 `RAY_NODE_IP` 的本地接口推导，可通过 `HCCL_SOCKET_IFNAME` 和 `GLOO_SOCKET_IFNAME` 指定。外部 RL Insight 服务需预先启动。

## 部署验证

客户端从训练机访问 Agent DX 的 `/healthz`。实际验收先用 SDK 创建并释放一个沙箱，确认镜像可拉取、容器内命令能执行、反向隧道能回连模型网关，再启动训练。

- [Agent DX 部署文档](https://github.com/openJiuwen-ai/agent-dx/blob/master/docs/deployment/adxctl.md)
- [sandboxd 宿主机要求](https://github.com/openJiuwen-ai/agent-dx/blob/master/docs/deployment/standalone.md)
- [EROFS 与 OCI Runtime](https://github.com/openJiuwen-ai/agent-dx/blob/master/docs/deployment/runtime-environment.md)
