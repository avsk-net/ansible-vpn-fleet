#!/usr/bin/env bash
# Failure drills. Each one asserts the outcome, so a drill that does not behave as documented exits non-zero.
# Usage: scripts/drills.sh lockout|bad-sshd|host-down|empty-inventory|all
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
PLAY=(ansible-playbook playbooks/site.yml)
FAILS=0

expect() {  # description, then a command that must succeed
  local d="$1"; shift
  if "$@" >/dev/null 2>&1; then echo "  PASS  $d"; else echo "  FAIL  $d"; FAILS=$((FAILS + 1)); fi
}
not()         { ! "$@"; }
has()         { grep -q -- "$1" <<<"$2"; }
no_backup()   { ! ansible "$1" -m shell -a "ls /etc/ssh/sshd_config.d/" -o | grep -q "~"; }
no_change()   { ! "${PLAY[@]}" --limit "$1" --tags ssh | grep -qE "^vpn-.*changed=[1-9]"; }
reachable()   { ansible "$1" -m ping -T 5 2>&1 | grep -q SUCCESS; }
dropin_hash() { ansible "$1" -m command -a "md5sum /etc/ssh/sshd_config.d/10-hardening.conf" -o 2>/dev/null | grep -oE '[0-9a-f]{32}' | head -1; }

wait_reachable() {  # host, max polls
  for i in $(seq 1 "$2"); do
    reachable "$1" && { echo "  -> $1 reachable again after ~$((i * 3))s"; return 0; }
    sleep 3
  done
  echo "  -> $1 STILL UNREACHABLE"; return 1
}

lockout() {
  local h=vpn-us-04 out rc
  echo "DRILL lockout: push a firewall that blocks SSH to $h (rollback timer = 20s)"
  out=$("${PLAY[@]}" --limit "$h" --tags firewall -e '{"base_firewall_tcp_ports":[],"base_firewall_rollback_seconds":20}' 2>&1); rc=$?
  expect "the play failed (rc=$rc)" test "$rc" -ne 0
  # The play's own probe waits ~23 s, so the 20 s timer has usually healed the host by the time it returns.
  # The probe timing out is the proof that the lockout was real.
  expect "the play's reachability probe timed out (the lockout was real)" has "timed out waiting for ping" "$out"
  expect "the rollback timer healed it within 45 s" wait_reachable "$h" 15
}

bad-sshd() {
  local h=vpn-nl-01 before after rc out
  echo "DRILL bad-sshd: invalid sshd port on $h"
  expect "a good drop-in is in place first" "${PLAY[@]}" --limit "$h" --tags ssh
  before=$(dropin_hash "$h")
  out=$("${PLAY[@]}" --limit "$h" --tags ssh -e base_ssh_port=abc 2>&1); rc=$?
  expect "the play failed (rc=$rc)" test "$rc" -ne 0
  expect "the failure says the previous drop-in was restored" has "previous drop-in restored" "$out"
  expect "sshd was never asked to reload the bad file" not has "TASK \\[base : Reload sshd" "$out"
  expect "the host is still reachable" reachable "$h"
  after=$(dropin_hash "$h")
  expect "the previous drop-in is back, byte for byte ($before)" test -n "$before" -a "$before" = "$after"
  expect "no leftover backup file" no_backup "$h"
  expect "a later good run changes nothing" no_change "$h"
}

host-down() {
  local h=vpn-sg-03 out rc
  echo "DRILL host-down: stop $h, then run the full rollout"
  docker stop "$h" >/dev/null
  out=$("${PLAY[@]}" 2>&1); rc=$?
  docker start "$h" >/dev/null; echo "  restarted $h"
  expect "the run failed (rc=$rc)" test "$rc" -ne 0
  expect "preflight named the dead host as UNREACHABLE" has "UNREACHABLE" "$out"
  expect "no role task ran anywhere, so nothing was changed" not has "TASK \\[base" "$out"
  wait_reachable "$h" 20
}

empty-inventory() {
  local empty out rc
  echo "DRILL empty-inventory: a run with no nodes must not report success"
  empty=$(mktemp); echo "# no hosts" > "$empty"
  out=$(ansible-playbook -i "$empty" playbooks/site.yml 2>&1); rc=$?
  rm -f "$empty"
  expect "the run failed (rc=$rc)" test "$rc" -ne 0
  expect "the message says there is nothing to deploy to" has "No hosts in group vpn_nodes" "$out"
}

case "${1:-}" in
  lockout) lockout ;; bad-sshd) bad-sshd ;; host-down) host-down ;; empty-inventory) empty-inventory ;;
  all) lockout; bad-sshd; host-down; empty-inventory ;;
  *) echo "usage: $0 lockout|bad-sshd|host-down|empty-inventory|all" >&2; exit 2 ;;
esac
if [ "$FAILS" -ne 0 ]; then echo "DRILL FAILED: $FAILS expectation(s) not met"; exit 1; fi
echo "drill ok"
