#!/usr/bin/env python3
"""Dynamic inventory: discovers the lab fleet from Docker labels.

In production the same contract would be backed by your CMDB, cloud tags or
NetBox. The playbooks only ever see groups, never IPs:

  vpn_nodes          every node
  region_<code>      one group per region (nl, de, sg ...)
  canary / rest      canaries (label fleet.canary=true) go first, the rest follow
"""
import json
import subprocess
import sys
from collections import defaultdict

LABEL = "fleet=vpnlab"


def docker_inspect():
    ids = subprocess.run(
        ["docker", "ps", "-aq", "--filter", f"label={LABEL}"],
        check=True, capture_output=True, text=True,
    ).stdout.split()
    if not ids:
        return []
    out = subprocess.run(
        ["docker", "inspect", *ids], check=True, capture_output=True, text=True
    ).stdout
    return json.loads(out)


def build_inventory(containers):
    """Pure function (unit-tested): docker inspect JSON -> Ansible inventory JSON."""
    groups = defaultdict(lambda: {"hosts": []})
    hostvars = {}
    for c in sorted(containers, key=lambda x: x["Name"]):
        name = c["Name"].lstrip("/")
        labels = c["Config"]["Labels"]
        nets = c["NetworkSettings"]["Networks"]
        # A stopped container has no runtime IP; fall back to the address it was assigned.
        # Down hosts MUST stay in the inventory so the run reports them UNREACHABLE
        # instead of silently skipping them.
        ip = next(
            (n["IPAddress"] or (n.get("IPAMConfig") or {}).get("IPv4Address") for n in nets.values()
             if n["IPAddress"] or (n.get("IPAMConfig") or {}).get("IPv4Address")),
            None,
        )
        if not ip:
            continue
        region = labels.get("fleet.region", "unknown")
        hostvars[name] = {"ansible_host": ip, "region": region}
        groups["vpn_nodes"]["hosts"].append(name)
        groups[f"region_{region}"]["hosts"].append(name)
        tier = "canary" if labels.get("fleet.canary") == "true" else "rest"
        groups[tier]["hosts"].append(name)
    inventory = dict(groups)
    inventory["_meta"] = {"hostvars": hostvars}
    return inventory


def main(argv):
    if "--host" in argv:
        print(json.dumps({}))  # all vars are served via _meta in --list
        return 0
    print(json.dumps(build_inventory(docker_inspect()), indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
