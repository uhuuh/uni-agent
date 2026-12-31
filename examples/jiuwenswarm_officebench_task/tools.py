"""Shell entry point for OfficeBench tools inside the sandbox."""
import re
import shlex
import subprocess
import sys
from contextlib import redirect_stdout

INDEX_FIELDS = {"row_idx", "column_idx"}


def parameters(demo):
    # Some upstream DEMOs omit the closing brace. Read their named placeholders.
    return dict(re.findall(r"'(\w+)':\s*(\[[A-Z_]+\])", demo))


def action_demo(app, action, demo):
    argv = ["python3", "/tools.py", app, action]
    for name, placeholder in parameters(demo).items():
        argv.extend([f"--{name}", "1" if name in INDEX_FIELDS else placeholder])
    return f"{demo.partition('{')[0].rstrip()}\n{shlex.join(argv)}"


def malformed_action(app, actions):
    return "\n\n".join([
        "Malformed action! You must follow the given action format! Try a different action.",
        "Choose one action from the list as the next step:",
        *(f"- {action_demo(app, action, module.DEMO)}" for action, module in actions.items()),
    ])


def call_tool(app, action, options):
    # Only the sandbox needs the application dependencies.
    with redirect_stdout(sys.stderr):
        from apps import AVAILABLE_ACTIONS

    if app == "llm" or app not in AVAILABLE_ACTIONS:
        names = ", ".join(name for name in AVAILABLE_ACTIONS if name != "llm")
        raise SystemExit(f"Unknown app {app!r}. Choose one of {names}.")
    actions = AVAILABLE_ACTIONS[app]
    if action not in actions:
        return malformed_action(app, actions)

    module = actions[action]
    required = {f"--{name}" for name in parameters(module.DEMO)}
    if len(options) != 2 * len(required) or set(options[::2]) != required:
        return malformed_action(app, actions)

    args = dict(zip(options[::2], options[1::2]))
    for name in INDEX_FIELDS:
        flag = f"--{name}"
        if flag in args:
            try:
                args[flag] = str(int(args[flag]))
            except ValueError:
                return malformed_action(app, actions)

    # Preserve argument boundaries, including paths with spaces and quoted text.
    if app == "shell":
        command = args["--command"]
        argv = ["/bin/bash", "-c", command]
    else:
        argv = [sys.executable, module.__file__]
        for flag, value in args.items():
            argv.append(f"{flag}={value}")
    result = subprocess.run(argv, text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT if app == "shell" else subprocess.PIPE)
    if result.returncode:
        raise SystemExit((result.stderr or result.stdout).strip() or f"Action exited with status {result.returncode}")
    if app == "shell":
        return result.stdout.strip() or f"Successfully executed command: {command}. The output was [{result.stdout}]."
    return result.stdout.rsplit("OBSERVATION:", 1)[-1].strip()


if __name__ == "__main__":
    if len(sys.argv) < 2:
        raise SystemExit("Usage: python3 /tools.py APP ACTION --parameter value ...")
    print(call_tool(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None, sys.argv[3:]))
