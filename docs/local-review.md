# Review this project locally, step by step

Total time: about 25 minutes (9 of them are `make up` downloading packages).
Run every command from the repository root.

## 0. Prerequisites
```bash
docker ps >/dev/null && echo "docker ok"        # Docker running, your user can use it
python3 --version                               # 3.10+
make --version | head -1
```

## 1. Install the tooling (once)
```bash
python3 -m venv .venv && . .venv/bin/activate
pip install -r requirements.txt
ansible-galaxy collection install -r requirements.yml
```

## 2. Fast checks (no containers, ~1 minute)
```bash
make test     # 4 pytest tests for the inventory builder
make lint     # yamllint + ansible-lint (production profile)
```
Expect `4 passed` and `Passed: 0 failure(s) ... 'production' was required, and it passed`.

## 3. Read the code in this order (10 minutes)
1. `playbooks/site.yml` - preflight, canaries, batches. This is the story you tell in an interview.
2. `inventory/docker_fleet.py` - how hosts and groups are discovered.
3. `roles/base/tasks/firewall.yml` - the rollback timer (the best interview material).
4. `roles/base/tasks/main.yml` - sshd validate-then-reload.
5. `docs/adr/0001..0003` - why each choice was made.

## 4. Build and converge the fleet (~9 minutes)
```bash
make up
```
This generates secrets into `.lab/` and `inventory/group_vars/vpn_nodes/` (all gitignored), starts 6 containers and rolls
out to them. Watch the order in the output: **Preflight, then Canary (one host at a time), then the rest in batches.**

## 5. Look at what was built
```bash
make status                                         # 6 nodes, regions, which are canaries
ansible-inventory --graph                           # groups: canary, rest, region_*, vpn_nodes
ansible vpn_nodes -b -m command -a "sshd -T" | grep -E "permitrootlogin|passwordauthentication"
ansible vpn_nodes -b -m command -a "nft list chain inet filter input" | head -20
ansible vpn_nodes -b -m command -a "wg show wg0 listen-port"
```
Check the secrets are protected and not in Git:
```bash
head -c 40 inventory/group_vars/vpn_nodes/vault.yml; echo      # starts with $ANSIBLE_VAULT;1.1;AES256
git status --short --ignored | grep -E "lab|vault.yml|peers.yml"   # shown as ignored (!!)
git ls-files | grep -E "vault.yml$|peers.yml|\.lab" || echo "no secrets tracked"
```
Metrics: 401 without credentials, 200 with them:
```bash
IP=$(docker inspect -f '{{(index .NetworkSettings.Networks "vpnfleet").IPAddress}}' vpn-nl-01)
curl -s -o /dev/null -w "no creds: %{http_code}\n" "http://$IP:9100/metrics"
PW=$(ansible-vault view inventory/group_vars/vpn_nodes/vault.yml | awk '/node_exporter_password/ {print $2}' | tr -d '"')
curl -s -o /dev/null -w "with creds: %{http_code}\n" -u "scraper:$PW" "http://$IP:9100/metrics"
```

## 5b. Prove idempotency and dry-run
```bash
make idempotence      # must end with: idempotent: changed=0 on all 6 hosts
make check            # --check --diff dry run, changes nothing
```

## 6. Failure drills (about 3 minutes each)
```bash
make drill-lockout        # firewall blocks SSH, play FAILS, host heals itself after ~20s
make drill-bad-sshd       # invalid sshd config is rejected, the PREVIOUS drop-in is restored, host stays reachable
make drill-host-down      # a dead node: preflight aborts before ANY change
make drill-empty-inventory # a run with no nodes must fail, not report success
make drills               # all four
```
Each drill **asserts** its outcome: lines start with `PASS` or `FAIL`, and it ends with `drill ok` (or `DRILL FAILED` and a non-zero exit).
These are the stories for "tell me about a failure you designed for".

## 7. Role tests with Molecule (about 5 minutes)
```bash
make molecule
```
Each role goes through create, converge, idempotence, verify, destroy. All three should finish without errors.

## 8. Clean up
```bash
make destroy     # remove containers and network
make clean       # also remove .lab/ keys and generated secrets
docker image rm vpnfleet-node:local   # optional, frees about 240 MB
```

## Troubleshooting
| Symptom | Fix |
|---------|-----|
| `Cannot connect to the Docker daemon` | start Docker; add your user to the `docker` group |
| A converge hangs on `apt` | network is slow; wait, or re-run `make deploy` (safe to repeat) |
| `UNREACHABLE` right after `make fleet` | systemd is still booting; wait 5 s and re-run `make deploy` |
| `vault password file not found` | run `make init` |
| Molecule: `No such image vpnfleet-node:local` | run `make fleet` once (it builds the image) |
