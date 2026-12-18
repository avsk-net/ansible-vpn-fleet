#!/usr/bin/env bash
# Reproduce the failure scenarios from the README. Needs a running fleet (make up).
# Usage: scripts/drills.sh lockout|bad-sshd|host-down
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
PLAY="ansible-playbook playbooks/site.yml"

wait_reachable() {  # host, max polls
  for i in $(seq 1 "$2"); do
    ansible "$1" -m ping -T 5 2>&1 | grep -q SUCCESS && { echo "  -> $1 reachable again after ~$((i * 3))s"; return 0; }
    sleep 3
  done
  echo "  -> $1 STILL UNREACHABLE"; return 1
}

lockout() {
  local h=vpn-us-04
  echo "DRILL lockout: push a firewall that blocks SSH to $h (rollback timer = 20s)"
  $PLAY --limit "$h" --tags firewall -e '{"base_firewall_tcp_ports":[],"base_firewall_rollback_seconds":20}' 2>&1 \
    | grep -E "^fatal|PLAY RECAP|^vpn-" | cut -c1-140
  echo "  expected: play FAILED and host unreachable right now; the timer heals it:"
  wait_reachable "$h" 15
}

bad-sshd() {
  local h=vpn-nl-01
  echo "DRILL bad-sshd: invalid sshd port on $h"
  $PLAY --limit "$h" --tags ssh -e base_ssh_port=abc 2>&1 | grep -E "^fatal|rescued|^vpn-" | cut -c1-140
  echo "  expected: validation failed, drop-in removed, host still reachable:"
  ansible "$h" -m ping 2>&1 | grep -E "SUCCESS|UNREACHABLE" | cut -c1-60
  $PLAY --limit "$h" --tags ssh 2>&1 | grep -E "^vpn-" | cut -c1-120
}

host-down() {
  local h=vpn-sg-03
  echo "DRILL host-down: stop $h, then run the full rollout"
  docker stop "$h" >/dev/null
  $PLAY 2>&1 | grep -E "^PLAY \[Preflight|UNREACHABLE|^PLAY \[Canary|^vpn-" | cut -c1-140
  echo "  expected: preflight aborts BEFORE any change (every host ok=1)."
  docker start "$h" >/dev/null; echo "  restarted $h"
}

case "${1:-}" in
  lockout) lockout ;; bad-sshd) bad-sshd ;; host-down) host-down ;;
  *) echo "usage: $0 lockout|bad-sshd|host-down" >&2; exit 2 ;;
esac
