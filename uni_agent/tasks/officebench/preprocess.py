"""Convert the local OfficeBench cases into Uni-Agent parquet datasets."""
import argparse
import ast
import json
import random
import re
from collections import defaultdict
from pathlib import Path

from datasets import Dataset


def read_assignment(path: Path, name: str) -> ast.expr:
    # The upstream app descriptions are literals; reading them requires no Bench dependencies.
    for node in ast.parse(path.read_text()).body:
        if isinstance(node, ast.Assign) and any(
            isinstance(target, ast.Name) and target.id == name for target in node.targets
        ):
            return node.value
    raise ValueError(f"{name} not found in {path}")


def build_tool_catalog(root: Path) -> str:
    apps = root / "apps"
    registry = apps / "__init__.py"
    available_apps = read_assignment(registry, "AVAILABLE_APPS")
    available_actions = read_assignment(registry, "AVAILABLE_ACTIONS")
    actions_by_app = {
        ast.literal_eval(key): value
        for key, value in zip(available_actions.keys, available_actions.values)
    }
    lines = []
    for key, module in zip(available_apps.keys, available_apps.values):
        app = ast.literal_eval(key)
        app_path = apps / module.id
        lines.append(ast.literal_eval(read_assignment(app_path / "__init__.py", "INTRO")))
        actions = actions_by_app[app]
        for action_key, action_module in zip(actions.keys, actions.values):
            action = ast.literal_eval(action_key)
            demo = ast.literal_eval(read_assignment(app_path / f"{action_module.attr}.py", "DEMO"))
            description, _, arguments = demo.partition("{")
            description = description.rstrip(" :")
            if app == "shell":
                command = "Use your native shell tool"
            elif app == "llm":
                command = "Use your own model to answer or generate text"
            else:
                flags = re.findall(r"'(\w+)':\s*\[([^\]]+)\]", arguments)
                parameters = " ".join(f"--{name} <{value}>" for name, value in flags)
                command = f"office {app} {action} {parameters}".rstrip()
            lines.append(f"  - {action}: {description}. {command}")
    return "\n".join(lines)


def build_prompt(metadata: dict, tools: str) -> list[dict]:
    prompt = f"""Today is {metadata['date']} ({metadata['weekday']}). The current time is {metadata['time']}. You are an AI assistant for user {metadata['username']}.
You can help solve the task step by step.
You can interact with an operation system and use apps to solve the task.
You can find files for your task in /testbed/data. If you don't know the filenames, use the shell tool to list the directory.

You have following apps installed in the system:
{tools}

Use your shell tool to run the office commands. Replace placeholders with actual values and quote arguments containing spaces. Run office APP ACTION -- --help for the exact arguments, including optional parameters.
Local email accounts are stored under /testbed/emails, and calendars under /testbed/calendar.
Complete the requested changes and verify the final files within 20 agent iterations.
When finished, write the answer to /testbed/data/answer.txt. If the task is not a question, write None.
Once the task is complete and answer.txt has been written, return a brief final response (for example, Task completed.) and end the conversation without any further tool calls.

## Task
{metadata['problem_statement']}"""
    return [{"role": "user", "content": prompt}]


def build_rows(root: Path) -> list[dict]:
    tools = build_tool_catalog(root)
    rows = []
    for path in sorted(root.glob("tasks/*/subtasks/*.json"),
                       key=lambda p: (*map(int, p.parents[1].name.split("-")), int(p.stem))):
        config = json.loads(path.read_text())
        task_id = path.parents[1].name
        metadata = {
            "instance_id": f"{task_id}/{path.stem}",
            "task_id": task_id,
            "subtask_id": path.stem,
            "username": config["username"],
            "date": config["date"],
            "weekday": config["weekday"],
            "time": config["time"],
            "problem_statement": config["task"],
        }
        prompt = build_prompt(metadata, tools)
        rows.append({
            "data_source": "officebench",
            "prompt": prompt,
            "extra_info": {
                "tools_kwargs": {"task": {"name": "officebench", "metadata": metadata}}
            },
        })
    return rows


def split_rows(rows: list[dict], val_ratio: float, seed: int) -> tuple[list[dict], list[dict]]:
    # Keep subtasks sharing a testbed together, stratified by app count.
    rows_by_task = defaultdict(list)
    tasks_by_category = defaultdict(set)
    for row in rows:
        task_id = row["extra_info"]["tools_kwargs"]["task"]["metadata"]["task_id"]
        rows_by_task[task_id].append(row)
        tasks_by_category[task_id.split("-")[0]].add(task_id)

    # Ref: https://github.com/awslabs/agentcore-rl-toolkit/blob/v0.3.0/src/agentcore_rl_toolkit/backends/verl/examples/office_bench_agent/preprocess_officebench.py
    rng = random.Random(seed)
    val_tasks = set()
    for category in sorted(tasks_by_category):
        task_ids = sorted(tasks_by_category[category])
        rng.shuffle(task_ids)
        val_tasks.update(task_ids[:round(len(task_ids) * val_ratio)])

    train, val = [], []
    for task_id, task_rows in rows_by_task.items():
        (val if task_id in val_tasks else train).extend(task_rows)
    if not train or not val:
        raise ValueError("val-ratio must leave at least one task in each split")
    return train, val


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--officebench-root", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument("--val-ratio", type=float, default=0.2)
    parser.add_argument("--seed", type=int, default=42)
    args = parser.parse_args()
    if not 0 < args.val_ratio < 1:
        parser.error("--val-ratio must be between 0 and 1")
    rows = build_rows(args.officebench_root)
    train, val = split_rows(rows, args.val_ratio, args.seed)
    args.output_dir.mkdir(parents=True, exist_ok=True)
    for name, subset in (("officebench", rows), ("officebench_train", train), ("officebench_val", val)):
        Dataset.from_list(subset).to_parquet(str(args.output_dir / f"{name}.parquet"))
        print(name, len(subset))


if __name__ == "__main__":
    main()
