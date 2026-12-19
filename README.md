# ansible-vpn-fleet

[![ci](https://github.com/avsk-net/ansible-vpn-fleet/actions/workflows/ci.yml/badge.svg)](https://github.com/avsk-net/ansible-vpn-fleet/actions/workflows/ci.yml)

Ansible that provisions and safely rolls out a fleet of WireGuard VPN nodes: hardening,
VPN service and monitoring, deployed canary-first with health gates. It is the codified
version of the problem "I run 150+ VPN servers and a bad change must never take them all down."

The fleet is Debian 12 + systemd + sshd containers, so the whole thing runs on a laptop for free
and anyone can reproduce it with one command.

```
make up           # secrets + 6-node fleet + rolling deploy
make idempotence  # 2nd run must report changed=0 on every host
make destroy      # remove everything
```

Requirements: Docker, Python 3.10+, `make`. Then `python -m venv .venv && . .venv/bin/activate &&
pip install -r requirements.txt && ansible-galaxy collection install -r requirements.yml`.

## Architecture
See [docs/architecture.md](docs/architecture.md) for the diagram. In short: a dynamic inventory reads the
fleet from Docker labels; `playbooks/site.yml` runs a preflight, then canaries one at a time, then the rest
in batches of 25% / 50% / 100%, with post-deploy gates after every batch.

| Role | What it does |
|------|--------------|
| `base` | sshd keys-only (validated with `sshd -t`), `visudo`-validated sudoers, nftables default-deny, chrony, auditd |
| `wireguard` | `wg0`, server key generated **on the host**, vault-held preshared key, live peer reload with `wg syncconf` |
| `node_exporter` | metrics on :9100, basic auth, reachable only from the fleet network |

## Design decisions
* [0001 Systemd containers as the lab fleet](docs/adr/0001-containers-as-lab-fleet.md)
* [0002 Canary first, then percentage batches](docs/adr/0002-rolling-deploy-with-canaries.md)
* [0003 Dead-man's-switch for firewall changes](docs/adr/0003-firewall-rollback-timer.md)

## Failure scenarios I actually ran
Results from this repo, on the 6-node lab fleet.

| Scenario | What happened | Fix / guarantee |
|----------|---------------|-----------------|
| Firewall change that blocks SSH | Host became unreachable, play failed, host **recovered by itself** after the 20 s rollback timer. The persisted `/etc/nftables.conf` was also restored byte-for-byte (a reboot would not have re-locked it). | [ADR 0003](docs/adr/0003-firewall-rollback-timer.md) |
| Invalid sshd config (`base_ssh_port=abc`) | `sshd -t` failed, the play failed, sshd was never asked to reload, host stayed reachable, and the **previous good drop-in was restored byte for byte** (an earlier version deleted it, which left the node on defaults). `make drill-bad-sshd` asserts each of those. | validate-then-reload, restore-on-failure in `base` |
| Run with no nodes (empty inventory) | An earlier version exited 0 (every play said "no hosts matched", which looks like a success). A first play now fails with "No hosts in group vpn_nodes". `make drill-empty-inventory` asserts it. | guard play in `playbooks/site.yml` |
| One node down mid-fleet | **First attempt: the run silently skipped it** (the inventory only listed running containers). Then Ansible's `max_fail_percentage` did not count the unreachable host, so the rollout continued. Fixed twice: inventory now lists stopped hosts, and a preflight play with `any_errors_fatal` aborts before any change. `--limit '!host'` rolls out around a known-down host on purpose. | `inventory/docker_fleet.py`, preflight play, unit test |
| Firewall `flush ruleset` | It wiped Docker's DNS NAT rules in the container, so apt could not resolve names. The role now manages only `table inet filter`. | ADR 0003 |

## Testing
| Check | Result |
|-------|--------|
| `molecule test` per role (converge, **idempotence**, verify) | base, wireguard, node_exporter all pass |
| Clean-room `make clean && make up` | passes in 9.4 min (apt downloads dominate); 33 tasks ok, 21 changed per host on the first run |
| Full-fleet run, second pass | `changed=0` on all 6 hosts (47 s) |
| `yamllint` + `ansible-lint` (`production` profile) | pass |
| `pytest` (inventory builder) | 4 passed |
| GitHub Actions | workflow in `.github/workflows/ci.yml` (actions pinned by SHA, `contents: read`); all five jobs (lint, fleet converge + idempotence, 3x Molecule) green on `main` |

## Security notes
* No secrets in Git. `make init` generates the vault password, an encrypted vault file and demo client keys into
  gitignored paths. `vault.yml.example` shows the shape. CI scans the full history with gitleaks.
* WireGuard private keys are created on the node with `umask 077` and never leave it.
* node_exporter requires basic auth (200 with credentials, 401 without, both asserted in the role).
* SSH: root login off, password auth off, `AllowUsers`, 3 auth tries.

`make drills` runs all four drills. Each one asserts what it expects (exit codes, messages, file hashes, reachability) and exits
non-zero if reality differs, instead of printing output for a human to eyeball.

## Lab limitations (so nothing is hidden)
* `auditd` and `chrony` need kernel privileges a container does not have. The roles skip them when
  `ansible_virtualization_type == docker`; on VMs they run.
* `net.ipv4.ip_forward` is set at `docker run` in the lab, by the role on real hosts.
* Tested with 6 nodes. `FLEET_SIZE` accepts up to 20 but I have not run 20 on this machine.
* node_exporter is served over plain HTTP with basic auth; production would add TLS (`--web.config` supports it).

## What I would do next
1. A Prometheus job that scrapes the fleet using the same dynamic inventory (service discovery from the same source).
2. TLS for node_exporter with certs from a private CA.
3. Replace the Docker-label inventory with NetBox or cloud tags, keeping the same group contract.
4. Run the same playbook against real VMs (multipass or cloud) in CI as a nightly job.
