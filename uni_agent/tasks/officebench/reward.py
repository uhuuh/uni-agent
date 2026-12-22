"""Run the original OfficeBench evaluator inside the benchmark sandbox."""
from pathlib import Path


async def evaluate(sandbox, bench_root: Path, case: Path) -> float:
    task_id = case.parents[1].name
    subtask_id = case.stem

    # The upstream CLI contains an f-string that requires Python 3.12.
    source = (bench_root / "evaluation.py").read_text()
    source = source.replace('model_name.replace("/", "_")}_{tag_name}/testbed',
                            "model_name.replace('/', '_')}_{tag_name}/testbed")
    await sandbox.write_file("/eval/evaluation.py", source)
    await sandbox.upload(bench_root / "utils/evaluate.py", "/eval/utils/evaluate.py")

    config_dir = f"/eval/tasks/{task_id}/subtasks"
    result = await sandbox.exec(["mkdir", "-p", "/eval/utils", config_dir])
    if result.exit_code:
        raise RuntimeError(f"Preparing OfficeBench evaluator failed: {result.stderr}")
    await sandbox.upload(case, f"{config_dir}/{case.name}")

    script = """
import sys
sys.path.insert(0, "/")
from evaluation import evaluate_output

try:
    passed = evaluate_output(sys.argv[1], sys.argv[2], "/testbed")
except Exception as exc:
    print(f"Evaluation failed: {exc}")
    passed = False
print(int(passed))
"""
    result = await sandbox.exec(
        ["python3", "-c", script, task_id, subtask_id], workdir="/eval", timeout=120,
    )
    if result.exit_code:
        raise RuntimeError(f"OfficeBench evaluator failed: {result.stderr or result.stdout}")

    score = result.stdout.rstrip().rsplit("\n", 1)[-1]
    if score in {"0", "1"}:
        return float(score)
    raise RuntimeError(f"OfficeBench evaluator returned no valid result: {result.stdout}")
