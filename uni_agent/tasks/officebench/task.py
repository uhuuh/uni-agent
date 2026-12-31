"""Run OfficeBench using the agent's built-in shell."""
import re

from ..base import Task, TaskConfig, TaskResult
from ..registry import register_task
from .reward import evaluate


class OfficeBenchTaskConfig(TaskConfig):
    name: str = "officebench"


@register_task("officebench")
class OfficeBenchTask(Task):
    config_model = OfficeBenchTaskConfig

    async def run(self) -> TaskResult:
        cfg = self.config
        task_id = str(cfg.metadata["task_id"])
        subtask_id = str(cfg.metadata["subtask_id"])
        if not re.fullmatch(r"[123]-[0-9]+", task_id) or not re.fullmatch(r"[0-9]+", subtask_id):
            raise ValueError("Invalid OfficeBench case identifier")

        async with self.build_sandbox() as sandbox:
            prepared = await sandbox.exec([
                "bash", "-eu", "-c", """
                assets="/officebench/tasks/$1"
                if [[ ! -f "$assets/subtasks/$2.json" ]]; then
                    echo "OfficeBench case $1/$2 is missing from the image" >&2
                    exit 1
                fi

                if [[ -d "$assets/testbed" ]]; then
                    cp -a -- "$assets/testbed/." /testbed/
                    chown -R officebench:officebench /testbed
                fi
                """, "prepare-officebench", task_id, subtask_id,
            ])
            if prepared.exit_code:
                raise RuntimeError(f"Preparing OfficeBench sandbox failed: {prepared.stderr or prepared.stdout}")

            agent_result = await self.build_agent().run(
                sandbox=sandbox, messages=cfg.prompt, workdir="/testbed",
            )
            reward = await evaluate(sandbox, task_id, subtask_id, agent_name=cfg.agent.name)

        return TaskResult(
            reward=reward,
            accuracy=reward,
            finished=agent_result.finished,
            extra_info={"instance_id": cfg.metadata["instance_id"], "agent_info": agent_result.info},
        )
