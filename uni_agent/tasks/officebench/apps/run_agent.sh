#!/usr/bin/env bash

jiuwenswarm() {
    # The server clears legacy Harness activation during startup.
    /opt/jiuwenswarm/bin/python3.12 -P /apps/jiuwenswarm/register.py || return

    local prompt attempt status
    prompt=$(cat)
    for attempt in 1 2 3; do
        printf '%s' "$prompt" | command jiuwenswarm "$@" && return 0
        status=$?
        # CLI exit 3 occurs before it sends the chat request.
        if (( status != 3 || attempt == 3 )); then
            return "$status"
        fi
        sleep 2
    done
}

source /opt/jiuwenswarm/bin/run_agent.sh
