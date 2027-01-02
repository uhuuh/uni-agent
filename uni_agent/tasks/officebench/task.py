"""Run OfficeBench using the agent's built-in shell."""
import logging
import re

from ..base import Task, TaskConfig, TaskResult
from ..registry import register_task
from .reward import evaluate

logger = logging.getLogger(__name__)


class OfficeBenchTaskConfig(TaskConfig):
    name: str = "officebench"


@register_task("officebench")
class OfficeBenchTask(Task):
    config_model = OfficeBenchTaskConfig

    async def run(self) -> TaskResult:
        cfg = self.config
        task_id = str(cfg.metadata["task_id"])
        script = cfg.metadata.get("evaluation_script")
        if not isinstance(script, str) or not script:
            raise ValueError(
                "OfficeBench needs evaluation_script metadata. "
                "Regenerate the dataset with officebench.preprocess."
            )
        if not re.fullmatch(r"[123]-[0-9]+", task_id):
            raise ValueError("Invalid OfficeBench case identifier")

        async with self.build_sandbox() as sandbox:
            prepared = await sandbox.exec([
                "bash", "-eu", "-c", """
                assets="/officebench/tasks/$1"
                if [[ ! -d "$assets" ]]; then
                    echo "OfficeBench task $1 is missing from the image" >&2
                    exit 1
                fi

                mkdir /testbed
                if [[ -d "$assets/testbed" ]]; then
                    cp -a --no-preserve=ownership -- "$assets/testbed/." /testbed/
                fi
                mkdir -p /testbed/{data,emails,calendar}
                rm -rf -- /officebench
                """, "prepare-officebench", task_id,
            ])
            if prepared.exit_code:
                raise RuntimeError(f"Preparing OfficeBench sandbox failed: {prepared.stderr or prepared.stdout}")

            agent_result = await self.build_agent().run(
                sandbox=sandbox, messages=cfg.prompt, workdir="/testbed",
            )
            if agent_result.finished is False:
                logger.warning("OfficeBench case %s did not finish; skipping evaluation and assigning zero reward", task_id)
                reward = 0.0
            else:
                reward = await evaluate(sandbox, script)

        return TaskResult(
            reward=reward,
            accuracy=reward,
            finished=agent_result.finished,
            extra_info={"instance_id": cfg.metadata["instance_id"], "agent_info": agent_result.info},
        )
