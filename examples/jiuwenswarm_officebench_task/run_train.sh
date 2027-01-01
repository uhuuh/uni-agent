#!/usr/bin/env bash
set -eu
runtime=$(python3 -c '
import json, os
keys = ("RUN_DIR", "PYTHONPATH")
print(json.dumps({"env_vars": {key: os.environ[key] for key in keys if key in os.environ}}))
')
exec ray job submit --address "http://127.0.0.1:$RAY_DASHBOARD_PORT" --runtime-env-json "$runtime" -- \
    python3 -u -m verl.trainer.main_ppo --config-path "$(realpath "$(dirname "$0")")" --config-name train "$@"
