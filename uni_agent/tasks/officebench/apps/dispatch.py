"""Use the original OfficeBench registry and action entrypoints."""

import json
import os
import shlex
import subprocess
import sys
from contextlib import redirect_stdout
from difflib import get_close_matches
from inspect import Parameter, signature

sys.path.insert(0, "/")
# Some OfficeBench dependencies print warnings while importing.
with redirect_stdout(sys.stderr):
    from apps import AVAILABLE_ACTIONS, AVAILABLE_APPS  # noqa: E402


INDEX_FIELDS = {"row_idx", "column_idx"}


def required_fields(module):
    return {
        name for name, parameter in signature(module.main).parameters.items()
        if parameter.default is Parameter.empty
    }


def tool_description(app, actions):
    action_fields = {action: required_fields(module) for action, module in actions.items()}
    fields = set.union(*action_fields.values())
    common_fields = set.intersection(*action_fields.values())
    input_params = {
        "type": "object",
        "properties": {
            "action": {"type": "string", "enum": list(actions)},
            **{
                name: {"type": "integer" if name in INDEX_FIELDS else "string"}
                for name in sorted(fields)
            },
        },
        "required": ["action", *sorted(common_fields)],
        "additionalProperties": False,
    }
    action_requirements = [
        {
            "if": {"properties": {"action": {"const": action}}},
            "then": {"required": sorted(required - common_fields)},
        }
        for action, required in action_fields.items()
        if required - common_fields
    ]
    if action_requirements:
        input_params["allOf"] = action_requirements
    return {
        "description": "\n".join([AVAILABLE_APPS[app].INTRO, *(module.DEMO for module in actions.values())]),
        "input_params": input_params,
    }


def action_example(action, fields):
    args = {name: 1 if name in INDEX_FIELDS else f"<{name}>" for name in sorted(fields)}
    return f"Example arguments {json.dumps({'action': action, **args})}"


def invoke_action(app, actions):
    args = json.load(sys.stdin)
    action = args.pop("action")
    if action not in actions:
        message = f"Unknown action {action!r} for {app}. Choose one of {', '.join(actions)}."
        matches = get_close_matches(action, actions, n=1)
        if matches:
            candidate = matches[0]
            message += " " + action_example(candidate, required_fields(actions[candidate]))
        raise SystemExit(message)
    module = actions[action]
    fields = required_fields(module)
    missing, extra = fields - args.keys(), args.keys() - fields
    if missing or extra:
        problems = [f"Invalid arguments for {app}.{action}."]
        if missing:
            problems.append(f"Missing required fields {', '.join(sorted(missing))}.")
        if extra:
            problems.append(f"Unexpected fields {', '.join(sorted(extra))}.")
        problems.append(action_example(action, fields))
        raise SystemExit(" ".join(problems))
    command = module.construct_action(os.getcwd(), args={"app": app, "action": action, **args})
    result = subprocess.run(shlex.split(command), capture_output=True, text=True)
    if result.returncode:
        raise SystemExit((result.stderr or result.stdout).strip() or f"Action exited with status {result.returncode}")
    print(result.stdout.rsplit("OBSERVATION:", 1)[-1].strip())


def main() -> None:
    apps = {app: actions for app, actions in AVAILABLE_ACTIONS.items() if app not in {"shell", "llm"}}
    app = sys.argv[1]
    if app == "--describe":
        print(json.dumps({name: tool_description(name, actions) for name, actions in apps.items()}))
    elif app in apps:
        invoke_action(app, apps[app])
    else:
        raise SystemExit(f"Unknown app {app!r}. Choose one of {', '.join(apps)}.")


if __name__ == "__main__":
    main()
