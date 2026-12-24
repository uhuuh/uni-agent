"""Native app tools that execute the original OfficeBench actions."""

import asyncio
import json
from pathlib import Path

from openjiuwen.core.foundation.tool import LocalFunction, ToolCard, ToolExposure


class OfficeBenchCommand(LocalFunction):
    def __init__(self, app: str):
        self.app = app
        catalog = json.loads(Path(__file__).with_name("catalog.json").read_text())
        super().__init__(
            card=ToolCard(
                name=app,
                exposure=ToolExposure.DIRECT,
                parallel_safe=False,
                **catalog[app],
            ),
            func=self.run_action,
        )

    async def run_action(self, action: str, **parameters) -> str:
        request = {"action": action, **{key: value for key, value in parameters.items() if value is not None}}
        process = await asyncio.create_subprocess_exec(
            "/usr/bin/python3", str(Path(__file__).with_name("dispatch.py")), self.app,
            cwd="/testbed",
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )
        try:
            stdout, stderr = await process.communicate(json.dumps(request).encode())
        except asyncio.CancelledError:
            if process.returncode is None:
                process.kill()
            await process.wait()
            raise
        if process.returncode:
            return (stderr or stdout).decode(errors="replace").strip() or f"Action exited with status {process.returncode}"
        return stdout.decode(errors="replace").strip()
