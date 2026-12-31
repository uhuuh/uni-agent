"""Build per-case scoring scripts and run them after the agent exits."""
import base64
import io
import logging
import tarfile
from pathlib import Path

from ...sandbox import Sandbox

logger = logging.getLogger(__name__)

_EVALUATE = """
import base64
import io
import os
import runpy
import shutil
import sys
import tarfile
from pathlib import Path

testbed = Path("/testbed")
if not testbed.is_dir() or testbed.is_symlink() or any(
    path.is_symlink() or not (path.is_file() or path.is_dir())
    for path in testbed.rglob("*")
):
    print("Evaluation failed: /testbed must contain only regular files and directories")
    print(0)
    sys.exit(0)

# TODO 为什么这里一定需要这个，最好直接/吧
root = Path("/officebench")
root.mkdir(mode=0o700)
with tarfile.open(fileobj=io.BytesIO(base64.b64decode(assets)), mode="r:gz") as tar:
    tar.extractall(root, filter="data")
os.chdir(root)
sys.path.insert(0, "/")
evaluator = runpy.run_path(str(root / "utils/evaluate.py"))

case = Path("tasks") / task_id
if (case / "testbed").is_dir():
    cache = case / "cache" / subtask_id
    cache.mkdir(parents=True)
    (cache / "testbed").symlink_to("../../testbed", target_is_directory=True)

output = case / "outputs" / subtask_id / "agent" / "testbed"
shutil.copytree(testbed, output)
try:
    passed = all(
        evaluator[rule["function"]](str(output), rule["args"])
        for rule in rules
    )
except Exception as exc:
    print(f"Evaluation failed: {exc}")
    passed = False
print(int(passed))
"""


def build_evaluation_script(root: Path, task_id: str, subtask_id: str, rules: list[dict]) -> str:
    """Package the evaluator and the task's original scoring files."""
    case = Path("tasks") / task_id
    helper = Path("utils/evaluate.py")
    archive = io.BytesIO()
    with tarfile.open(fileobj=archive, mode="w:gz") as tar:
        tar.add(root / helper, arcname=str(helper))
        for name in ("reference", "testbed"):
            directory = case / name
            if (root / directory).is_dir():
                tar.add(root / directory, arcname=str(directory))

    assets = base64.b64encode(archive.getvalue()).decode("ascii")
    return (
        f"task_id = {task_id!r}\nsubtask_id = {subtask_id!r}\n"
        f"rules = {rules!r}\nassets = {assets!r}\n"
        + _EVALUATE
    )


async def evaluate(sandbox: Sandbox, script: str) -> float:
    remote_script = "/tmp/eval.py"
    await sandbox.write_file(remote_script, script)
    result = await sandbox.exec(["python3", "-I", remote_script], workdir="/", timeout=120)
    if result.exit_code:
        raise RuntimeError(f"OfficeBench evaluator failed: {result.stderr or result.stdout}")

    for line in result.stdout.splitlines():
        if line.startswith("Evaluation failed:"):
            logger.warning("OfficeBench verifier: %s", line)

    score = result.stdout.rstrip().rsplit("\n", 1)[-1]
    if score in {"0", "1"}:
        return float(score)
    raise RuntimeError(f"OfficeBench evaluator returned no valid result: {result.stdout}")
