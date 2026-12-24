"""Run the original OfficeBench evaluator inside the benchmark sandbox."""
import logging
from pathlib import Path

logger = logging.getLogger(__name__)


async def evaluate(sandbox, bench_root: Path, case: Path) -> float:
    task_dir = case.parents[1]
    task_id = task_dir.name
    subtask_id = case.stem

    # Match the directory layout used by OfficeBench's evaluation.py.
    eval_root = "/eval"
    eval_task_dir = f"{eval_root}/tasks/{task_id}"
    config_dir = f"{eval_task_dir}/subtasks"
    cache_testbed = f"{eval_task_dir}/cache/{subtask_id}/testbed"
    output_dir = f"{eval_task_dir}/outputs/{subtask_id}/run"
    output_testbed = f"{output_dir}/testbed"

    result = await sandbox.exec([
        "mkdir", "-p", f"{eval_root}/utils", config_dir, output_dir,
        f"{cache_testbed}/data", f"{cache_testbed}/emails", f"{cache_testbed}/calendar",
    ])
    if result.exit_code:
        raise RuntimeError(f"Preparing OfficeBench evaluator failed: {result.stderr}")

    # The upstream CLI contains an f-string that requires Python 3.12.
    source = (bench_root / "evaluation.py").read_text()
    source = source.replace('model_name.replace("/", "_")}_{tag_name}/testbed',
                            "model_name.replace('/', '_')}_{tag_name}/testbed")
    await sandbox.write_file(f"{eval_root}/evaluation.py", source)
    # The upstream fallback references email_account before it is assigned.
    evaluator = (bench_root / "utils/evaluate.py").read_text().replace(
        "for email_account in os.path.basename(email_account):",
        "for email_account in (os.path.basename(path) for path in email_accounts):",
    )
    await sandbox.write_file(f"{eval_root}/utils/evaluate.py", evaluator)
    await sandbox.upload(case, f"{config_dir}/{case.name}")

    # Reconstruct the original pre-agent snapshot and keep references in their
    # original task-relative locations. They are only needed after the agent runs.
    testbed = task_dir / "testbed"
    if testbed.is_dir():
        await sandbox.upload(testbed, cache_testbed)
    reference = task_dir / "reference"
    if reference.is_dir():
        await sandbox.upload(reference, f"{eval_task_dir}/reference")

    result = await sandbox.exec(["cp", "-a", "/testbed", output_dir])
    if result.exit_code:
        raise RuntimeError(f"Preparing OfficeBench output failed: {result.stderr}")

    script = """
import sys
sys.path.insert(0, "/")
from evaluation import evaluate_output

try:
    passed = evaluate_output(sys.argv[1], sys.argv[2], sys.argv[3])
except Exception as exc:
    print(f"Evaluation failed: {exc}")
    passed = False
print(int(passed))
"""
    result = await sandbox.exec(
        ["python3", "-c", script, task_id, subtask_id, output_testbed],
        workdir=eval_root, timeout=120,
    )
    if result.exit_code:
        raise RuntimeError(f"OfficeBench evaluator failed: {result.stderr or result.stdout}")

    for line in result.stdout.splitlines():
        if line.startswith("Evaluation failed:"):
            logger.warning("OfficeBench %s/%s: %s", task_id, subtask_id, line)

    score = result.stdout.rstrip().rsplit("\n", 1)[-1]
    if score in {"0", "1"}:
        return float(score)
    raise RuntimeError(f"OfficeBench evaluator returned no valid result: {result.stdout}")
