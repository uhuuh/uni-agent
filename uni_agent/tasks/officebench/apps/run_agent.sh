#!/usr/bin/env bash

jiuwenswarm() {
    # The server clears legacy Harness activation during startup.
    /opt/jiuwenswarm/bin/python3.12 -P /apps/jiuwenswarm/register.py || return
    command jiuwenswarm "$@"
}

source /opt/jiuwenswarm/bin/run_agent.sh
