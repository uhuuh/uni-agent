# Jiuwenswarm OfficeBench

## 1. 环境准备

所有命令都从 Uni-Agent 仓库根目录执行。主机需要 Docker、匹配的 Ascend 驱动，以及访问源码、镜像、Python 包、模型和 Agent DX 发布包的网络。Agent DX 在独立容器内运行，宿主机的内核仍需满足 [sandboxd 部署要求](doc/agent_dx_docker_deployment.md#agent-dx-容器)。

主机 IP、NPU 卡号和服务地址在 [my/config.sh](config.sh) 配置。训练超参在 [train.yaml](../examples/jiuwenswarm_officebench_task/train.yaml)，沙箱镜像、agent 入口和 prompt 在 [task_config.yaml](../examples/jiuwenswarm_officebench_task/task_config.yaml)。

## 2. 单机安装与执行

默认单机配置可直接安装。安装会准备子模块、Agent DX、沙箱镜像、训练容器与 SDK、默认模型和 RL Insight。

```bash
bash my/install.sh
```

检查默认本地部署。如果配置了远程服务或自定义容器名，用实际值替换下面的地址和容器名。

```bash
curl -fsS http://127.0.0.1:8080/healthz
curl -fsS http://127.0.0.1:18180/healthz
docker exec hzk-office-bench-vllm030 python3 -c 'import adx_environment, datasets, rl_insight, uni_agent, verl'
```

只搭建环境时，检查通过后结束。收到训练指令后再执行下面的命令。每次运行会生成本次实验的数据，并启动 Ray 和训练。

```bash
bash my/run.sh
```

## 3. 双机安装与执行

两台机器的仓库、模型和实验目录必须位于相同的共享路径。训练 head 需要能通过免密 SSH 连接 worker，两台机器的训练网络也需要互通。默认由 head 提供 Agent DX 和 RL Insight，worker 可以复用这两个服务。

在 **head** 的仓库根目录设置两台机器的内网 IP。每台机器的卡号可在 `my/config.sh` 设置，head 使用 `ASCEND_RT_VISIBLE_DEVICES`，worker 使用 `RAY_WORKER_NPUS`。

```bash
export RAY_NODE_IP="<head 内网 IP>"
export RAY_WORKER_IP="<worker 内网 IP>"
bash my/install.sh
```

安装脚本会通过 SSH 准备 worker 的训练容器。安装时将 `RL_INSIGHT_SERVER_URL` 留空，让脚本在 head 启动本地服务。检查 head 的 Agent DX、RL Insight 健康接口，以及两台机器上的训练容器。准备开始训练时，在 **head** 执行：

```bash
RL_INSIGHT_SERVER_URL="http://$RAY_NODE_IP:18180" bash my/run.sh
```

这里用 head 的内网地址，worker 才能访问 RL Insight。复用已部署的远程 RL Insight 时，安装和执行都使用该远程地址。Agent DX 若也需要在两台机器上调度沙箱，见 [双机 Agent DX 部署](doc/agent_dx_docker_deployment.md#两台机器)。
