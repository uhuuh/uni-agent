# Jiuwenswarm OfficeBench Task

The example contains independent OfficeBench build and training steps.
The site-specific entry `my/run.sh` orchestrates these steps.

## 1. Prepare the sandbox provider

Start or connect to an existing Agent DX deployment and image registry.
The local site uses `my/deploy_agent_dx.sh deploy` and `my/deploy_agent_dx.sh start`.

## 2. Build the OfficeBench and Jiuwenswarm images

```bash
bash examples/jiuwenswarm_officebench_task/build_officebench.sh

# Build with a custom pip index.
bash examples/jiuwenswarm_officebench_task/build_officebench.sh --pip-index https://pypi.tuna.tsinghua.edu.cn/simple/

# Build with a Registry-qualified alias and push to Agent DX.
bash examples/jiuwenswarm_officebench_task/build_officebench.sh --registry 127.0.0.1:15000

```

`Dockerfile.officebench` follows the original OfficeBench Dockerfile and contains the benchmark dependencies, installed directly from the original OfficeBench repository.
Build the independent Jiuwenswarm Agent image with:

```bash
bash examples/jiuwenswarm_officebench_task/build_jiuwenswarm.sh --registry 127.0.0.1:15000
```

`Dockerfile.jiuwenswarm` contains the Python and Jiuwenswarm runtime, and copies
the example's `run_agent.sh`. Both images are pushed to the Agent DX registry using versioned tags.
`my/run.sh` builds either missing image. The Task uploads the original apps and
its embedded office CLI at episode start.

## 3. Prepare the training dataset

```bash
export RUN_DIR="$(cd .. && pwd)/exp/$(date +%Y%m%d_%H%M%S)"
python3 -m uni_agent.tasks.officebench.preprocess \
    --officebench-root ../OfficeBench --output-dir "$RUN_DIR/data" \
    --val-ratio 0.2 --seed 42
```

The script produces `officebench_train.parquet`, `officebench_val.parquet` and
`officebench.parquet` (all 300 tasks for standalone evaluation). By default,
20% of task IDs in each app-count category are randomly held out with seed 42.
Subtasks sharing one testbed always stay in the same split.

The split follows the [AWS AgentCore RL Toolkit preprocessing implementation](https://github.com/awslabs/agentcore-rl-toolkit/blob/v0.3.0/src/agentcore_rl_toolkit/backends/verl/examples/office_bench_agent/preprocess_officebench.py) and its [OfficeBench held-out experiment](https://awslabs.github.io/agentcore-rl-toolkit/guides/skyrl-hybrid-training/).
Each prompt contains the original application and operation descriptions adapted
to the office CLI.

## 4. Configure the task

`task_config.yaml` declares the benchmark image, Agent image mount,
sandbox provider and Agent entrypoint. Both image references use the local
Agent DX registry directly: `127.0.0.1:15000/officebench:0.1` and
`127.0.0.1:15000/jiuwenswarm:0.2`. The task implementation and reward are
in `uni_agent/tasks/officebench/`. The training YAML references this task configuration through TASK_CONFIG.

## 5. Start training

Inside the execution container:

```bash
bash examples/jiuwenswarm_officebench_task/run_train.sh examples/jiuwenswarm_officebench_task/train.yaml
```

The Hydra YAML contains the training parameters. The training launcher starts Ray and passes the YAML directly to Verl. Prepare the dataset first as above. Edit examples/jiuwenswarm_officebench_task/train.yaml to configure the site training run.
Each site run creates a directory under `../exp/YYYYMMDD_HHMMSS/`. Training and
validation rollout JSONL files are saved under its `rollout/` and `validation/`
subdirectories. The run directory also contains datasets, agent logs, Hydra
logs, and any saved checkpoints. Set RUN_DIR to choose an explicit directory. Set PROMPT_LENGTH, RESPONSE_LENGTH or TRAIN_SP to override the sequence lengths or sequence-parallel size; Hydra reads these environment variables and the launcher derives the token limits.

For the site, use the unified entry point:

```bash
bash my/run.sh
```

This starts Agent DX, prepares images, prepares the execution container and dataset, and invokes the training step.

## 6. Standalone inference and evaluation

With an existing Ray cluster, run inside the execution container:

```bash
LIMIT=1 bash examples/jiuwenswarm_officebench_task/run_infer_jiuwenswarm.sh
```

Omit LIMIT to evaluate the complete OfficeBench dataset. Set MODEL_PATH,
DATA_PATH, N and CONCURRENCY as needed. The script writes per-session logs and
the evaluation result JSON under the run directory's `agent_logs/` by default.

The Agent image must be available to the deployment and compatible with the
sandbox host architecture.
