"""Run the original OfficeBench evaluator inside the benchmark sandbox."""
import logging

logger = logging.getLogger(__name__)


async def evaluate(
    sandbox, task_id: str, subtask_id: str, *, agent_name: str,
) -> float:
    script = """
import subprocess
import sys
from pathlib import Path

from evaluation import evaluate_output

task_id, subtask_id, agent_name = sys.argv[1:]
task = Path("tasks") / task_id
output_dir = task / "outputs" / subtask_id / agent_name
output_dir.mkdir(parents=True, exist_ok=True)
subprocess.run(["cp", "-a", "/testbed", str(output_dir)], check=True)

# Diff checks use the upstream cache path to read the pristine input.
if (task / "testbed").is_dir():
    cache = task / "cache" / subtask_id
    cache.mkdir(parents=True, exist_ok=True)
    cached_testbed = cache / "testbed"
    if not cached_testbed.is_symlink():
        cached_testbed.symlink_to("../../testbed", target_is_directory=True)

try:
    passed = evaluate_output(task_id, subtask_id, str(output_dir / "testbed"))
except Exception as exc:
    print(f"Evaluation failed: {exc}")
    passed = False
print(int(passed))
"""
    result = await sandbox.exec(
        ["python3", "-c", script, task_id, subtask_id, agent_name.replace("/", "_")],
        workdir="/officebench", timeout=120,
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
