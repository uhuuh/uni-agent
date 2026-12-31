"""Convert the local OfficeBench cases into Uni-Agent parquet datasets."""
import argparse
import ast
import json
import random
import re
import shlex
from collections import defaultdict
from functools import lru_cache
from pathlib import Path

from .reward import build_evaluation_script

PROMPT_WIDTH = 57
INDEX_FIELDS = {"row_idx", "column_idx"}


def parameters(demo):
    # Some upstream DEMOs omit the closing brace. Read their named placeholders.
    return dict(re.findall(r"'(\w+)':\s*(\[[A-Z_]+\])", demo))


def action_demo(app, action, demo):
    argv = ["python3", "/tools.py", app, action]
    for name, placeholder in parameters(demo).items():
        argv.extend([f"--{name}", "1" if name in INDEX_FIELDS else placeholder])
    return f"{demo.partition('{')[0].rstrip()}\n{shlex.join(argv)}"


def assignment(path: Path, name: str):
    # Read metadata without importing OfficeBench's OCR, PDF and spreadsheet packages.
    for node in ast.parse(path.read_text(encoding="utf-8")).body:
        if isinstance(node, ast.Assign) and getattr(node.targets[0], "id", None) == name:
            return node.value
    raise ValueError(f"Missing {name} in {path}")


@lru_cache(maxsize=1)
def describe_tools(root: Path) -> str:
    apps = root / "apps"
    registry = assignment(apps / "__init__.py", "AVAILABLE_ACTIONS")
    lines = [
        " AVAILABLE TOOLS ".center(PROMPT_WIDTH, "="),
        "Prefer /tools.py when it supports the operation you need.",
    ]
    for key, actions in zip(registry.keys, registry.values):
        app = ast.literal_eval(key)
        if app == "llm":
            continue
        folder = apps / f"{app}_app"
        lines.append(f" {app.upper()} ".center(PROMPT_WIDTH, "-"))
        lines.append(ast.literal_eval(assignment(folder / "__init__.py", "INTRO")))
        for name, module in zip(actions.keys, actions.values):
            demo = ast.literal_eval(assignment(folder / f"{module.attr}.py", "DEMO"))
            lines.append(action_demo(app, ast.literal_eval(name), demo))
    return "\n\n".join(lines)


def build_prompt(config: dict, root: Path) -> str:
    return f"""{describe_tools(root)}

{" TASK DESCRIPTION ".center(PROMPT_WIDTH, "=")}

Today is {config["date"]} ({config["weekday"]}). The current time is {config["time"]}. You are an AI assistant for user {config["username"]}.
Task files are in /testbed/data. Local email accounts are stored in /testbed/emails, and calendars in /testbed/calendar.

{config["task"]}

When finished, write the answer to /testbed/data/answer.txt. If the task is not a question, write None."""


def build_rows(root: Path) -> list[dict]:
    rows = []
    for path in sorted(root.glob("tasks/*/subtasks/*.json"),
                       key=lambda p: (*map(int, p.parents[1].name.split("-")), int(p.stem))):
        config = json.loads(path.read_text())
        task_id = path.parents[1].name
        metadata = {
            "instance_id": f"{task_id}/{path.stem}",
            "task_id": task_id,
            "subtask_id": path.stem,
            "evaluation_script": build_evaluation_script(
                root, task_id, path.stem, config["evaluation"],
            ),
        }
        rows.append({
            "data_source": "officebench",
            "prompt": [{"role": "user", "content": build_prompt(config, root)}],
            "extra_info": {
                "tools_kwargs": {
                    "task": {"name": "officebench", "metadata": metadata},
                },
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
    from datasets import Dataset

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
