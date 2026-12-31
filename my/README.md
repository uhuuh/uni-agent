# Jiuwenswarm OfficeBench

从零搭建环境共 2 步。先配置主机和源码依赖，再从 head 的仓库根目录执行 `bash my/install.sh`。安装后先启动一次集群，后续训练复用该集群。

## 1. 配置

[my/config.sh](config.sh) 用一个环境变量 `RAY_NODES` 保存资源列表，首项为 head，各项用空格或换行分隔。可在运行脚本前导出该变量覆盖默认值。以下示例分别选择 4、2、1 张卡。

```bash
export RAY_NODES="192.168.0.120:4,5,6,7 192.168.0.51:1,3 192.168.0.52:6"
```

单机只保留一项，可用 `"auto:0,1,2,3"` 自动选择 IP。多机填写互通的 IPv4 地址。每台机器至少选择一张可用卡。

Ray 按每台主机实际卡数注册。veRL 按各机卡数的最大公约数创建等大的资源组。例如 4+2 卡对应 `trainer.nnodes=3`、`trainer.n_gpus_per_node=2`，共 6 卡。此时 `trainer.nnodes` 表示资源组数，物理主机仍为两台。

训练 YAML 将序列并行度和 FSDP 组大小固定为 4，每批 8 条提示，每条采样 8 次。训练总卡数需要是 4 的倍数，并且数据并行组数必须能整除 64。例如 4+4 卡可用，8+4 卡的 3 个数据并行组无法均分 64 条样本，需要调整批大小或采样数。

Ascend patch 在 `my/ascend_patch.py` 中，由 `my/config.sh` 的 `OFFICEBENCH_ASCEND_PATCHES` 加载。逗号分隔多个模块，空值关闭可选 patch。

OfficeBench 依赖放在 `my/dep/OfficeBench`，本地部署 Agent DX 时还需 `my/dep/agent-dx`。构建 `officebench:0.2` 时会把应用、用例和评分材料装入镜像。复用远端 Registry 时，需要先在该 Registry 提供这个镜像。

已有 Agent DX 或 RL Insight 时，在 [config.sh](config.sh) 设置 `ADX_ENV_FILE` 和 `RL_INSIGHT_SERVER_URL`。从零部署时留空，由安装脚本在 head 启动服务。本地 RL Insight 由安装脚本按默认端口 `18080` 启动。其他端口可填写已启动的 `RL_INSIGHT_SERVER_URL`。训练超参和任务定义分别在 [train.yaml](../examples/jiuwenswarm_officebench_task/train.yaml) 和 [task_config.yaml](../examples/jiuwenswarm_officebench_task/task_config.yaml)。

## 2. 安装

`MODEL_PATH` 指向用户已准备好的模型目录，默认是仓库同级的 `data/Qwen3.5-4B`。相对路径以仓库根目录为基准，多机训练使用各节点都能访问的同一路径。在 head 的仓库根目录执行一次。单机时 head 就是本机。主机需要 Python 3.9+、Docker、匹配的 Ascend 驱动，以及下载子模块、Python 包和镜像所需的网络。

```bash
bash my/install.sh
```

多机需要所有机器通过同一路径访问共享仓库、模型和实验目录，且 head 能免密 SSH 到每台 worker。安装脚本会连接各 worker 准备训练容器。沙箱运行要求见 [Agent DX 容器部署](agent_dx/README.md#agent-dx-容器)。

## 3. 启动 Ray 集群

在 head 执行一次。脚本按 `RAY_NODES` 启动 head，并通过 Docker 的 SSH 连接在各 worker 的训练容器中执行 `ray start`。head 不会在 worker 上再次调用 `prepare.sh`。命令结束后，Ray 继续在训练容器内运行。变更节点或卡号后需要在空闲时重新执行此命令，它会重启所选节点上的 Ray。

```bash
bash my/prepare.sh
```

## 4. 启动训练

每次从 head 执行。脚本在 `OUTPUT_DIR` 下创建独立实验目录并生成数据。`OUTPUT_DIR` 默认是仓库同级的 `exp`，相对路径以仓库根目录为基准。若输出目录位于已有容器的挂载范围之外，请在创建训练容器前设定路径，由安装脚本挂载该目录。

[run_train.sh](../examples/jiuwenswarm_officebench_task/run_train.sh) 通过 head 本机的 Dashboard 端口提交 Ray Job，等待训练结束。每次仅向作业传入 `RUN_DIR`。资源组、模型路径、CANN、补丁和服务连接来自 `prepare.sh` 启动的集群。修改这些配置后，在集群空闲时重新执行 `prepare.sh`。

```bash
bash my/run.sh
```
