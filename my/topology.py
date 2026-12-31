"""Validate RAY_NODES and print the resource groups and hosts for prepare.sh."""

import re
import subprocess
import sys
from ipaddress import IPv4Address
from math import gcd


def print_layout(spec: str) -> None:
    hosts = {}
    entries = spec.split()
    for entry in entries:
        ip, _, ids = entry.partition(":")
        if ip == "auto" and len(entries) == 1:
            route = subprocess.check_output(["ip", "-4", "route", "get", "1.1.1.1"], text=True).split()
            ip = route[route.index("src") + 1]
        ip = str(IPv4Address(ip))
        if ip in hosts:
            raise ValueError(f"Duplicate Ray host: {ip}")
        if not re.fullmatch(r"(0|[1-9][0-9]*)(,(0|[1-9][0-9]*))*", ids):
            raise ValueError(f"Invalid NPU list: {entry}")
        cards = ids.split(",")
        if len(cards) != len(set(cards)):
            raise ValueError(f"Duplicate NPU ID on {ip}: {ids}")
        hosts[ip] = cards

    if not hosts:
        raise ValueError("Set at least one host in RAY_NODES")
    counts = [len(cards) for cards in hosts.values()]
    group = gcd(*counts)
    print(group, sum(counts) // group)
    print(*hosts)
    print(*(",".join(cards) for cards in hosts.values()))


if __name__ == "__main__":
    try:
        print_layout(*sys.argv[1:])
    except (ValueError, IndexError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
