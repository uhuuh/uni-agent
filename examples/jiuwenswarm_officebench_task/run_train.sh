#!/usr/bin/env bash
set -eu
runtime=$(python3 -c 'import json, os; print(json.dumps({"env_vars": {"RUN_DIR": os.environ["RUN_DIR"]}}))')
exec ray job submit --address "http://127.0.0.1:$RAY_DASHBOARD_PORT" --runtime-env-json "$runtime" -- \
    python3 -u -m verl.trainer.main_ppo --config-path "$(realpath "$(dirname "$0")")" --config-name train "$@"
