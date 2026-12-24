"""OfficeBench task, independent of the selected Agent implementation."""
import os
import re
from pathlib import Path

from uni_agent.sandbox import ExecResult
from uni_agent.sandbox.agent_dx import AgentDxSandbox

from ..base import Task, TaskConfig, TaskResult
from ..registry import register_task
from .reward import evaluate


OFFICE_CLI = r'''#!/usr/bin/env python3
"""Expose the original OfficeBench app registry as a CLI."""
import sys
from inspect import Parameter, signature

import fire

sys.path.insert(0, "/")
from apps import AVAILABLE_ACTIONS, AVAILABLE_APPS  # noqa: E402


def main() -> None:
    # The Agent already supplies its own shell and model tools.
    applications = {name: actions for name, actions in AVAILABLE_ACTIONS.items()
                    if name not in {"shell", "llm"}}
    if len(sys.argv) == 1 or sys.argv[1] == "--help":
        print("Usage: office APP --help | office APP ACTION [--parameter value ...]")
        for app in applications:
            print(f"  {AVAILABLE_APPS[app].INTRO}")
        return

    app = sys.argv[1]
    if app not in applications:
        raise SystemExit(f"Unknown app: {app}")

    actions = applications[app]
    if len(sys.argv) == 2 or sys.argv[2] == "--help":
        print(AVAILABLE_APPS[app].INTRO)
        for action, module in actions.items():
            description = module.DEMO.partition("{")[0].rstrip(" :")
            flags = []
            for parameter in signature(module.main).parameters.values():
                name = parameter.name
                flag = f"--{name} <{name.upper()}>"
                flags.append(flag if parameter.default is Parameter.empty else f"[{flag}]")
            print(f"  {description}")
            print("  " + " ".join(["office", app, action, *flags]))
        return

    action = sys.argv[2]
    if action not in actions:
        raise SystemExit(f"Unknown operation: {app}/{action}")
    fire.Fire(actions[action].main, command=sys.argv[3:])


if __name__ == "__main__":
    main()
'''


class OfficeBenchTaskConfig(TaskConfig):
    name: str = "officebench"
    officebench_root: str


class OfficeBenchSandbox(AgentDxSandbox):
    def _result(self, result, command_id=None):
        status = getattr(result, "status", None)
        # A confirmed timeout can also carry truncated output.
        if getattr(status, "value", status) == "TIMED_OUT":
            return ExecResult(-1, "", "Agent DX command execution timed out")
        return super()._result(result, command_id)


@register_task("officebench")
class OfficeBenchTask(Task):
    config_model = OfficeBenchTaskConfig

    def build_sandbox(self):
        if self.config.sandbox.provider == "agent_dx":
            config = self.config.sandbox
            registry = os.getenv("ADX_REGISTRY", "127.0.0.1:15000").rstrip("/")
            image = config.image
            if image and "/" not in image:
                image = f"{registry}/{image}"
            mounts = [
                mount if "/" in mount.image
                else mount.model_copy(update={"image": f"{registry}/{mount.image}"})
                for mount in config.image_mounts
            ]
            return OfficeBenchSandbox.from_config(
                config.model_copy(update={"image": image, "image_mounts": mounts}),
            )
        return super().build_sandbox()

    async def run(self) -> TaskResult:
        cfg = self.config
        bench_root = Path(cfg.officebench_root).resolve()
        task_id = str(cfg.metadata["task_id"])
        subtask_id = str(cfg.metadata["subtask_id"])
        if not re.fullmatch(r"[123]-[0-9]+", task_id) or not subtask_id.isdecimal():
            raise ValueError("Invalid OfficeBench case identifier")

        case = bench_root / "tasks" / task_id / "subtasks" / f"{subtask_id}.json"
        testbed = bench_root / "tasks" / task_id / "testbed"
        if not case.is_file():
            raise FileNotFoundError(case)

        async with self.build_sandbox() as sandbox:
            await sandbox.upload(bench_root / "apps", "/apps")

            await sandbox.write_file("/usr/local/bin/office", OFFICE_CLI)
            result = await sandbox.exec(["chmod", "+x", "/usr/local/bin/office"])
            if result.exit_code:
                raise RuntimeError(f"Preparing OfficeBench tools failed: {result.stderr}")

            if testbed.is_dir():
                await sandbox.upload(testbed, "/testbed")
            result = await sandbox.exec([
                "mkdir", "-p", "/testbed/data",
                "/testbed/emails", "/testbed/calendar",
            ])
            if result.exit_code:
                raise RuntimeError(f"Preparing OfficeBench testbed failed: {result.stderr}")

            agent_result = await self.build_agent().run(
                sandbox=sandbox, messages=cfg.prompt, workdir="/testbed",
            )
            reward = await evaluate(sandbox, bench_root, case)

        return TaskResult(
            reward=reward,
            accuracy=reward,
            finished=agent_result.finished,
            extra_info={"instance_id": cfg.metadata["instance_id"], "agent_info": agent_result.info},
        )
