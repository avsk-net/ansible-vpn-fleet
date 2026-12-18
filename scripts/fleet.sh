#!/usr/bin/env bash
# Lab fleet lifecycle: create/destroy N systemd containers that behave like VPN servers.
# Usage: scripts/fleet.sh up|down|status   (FLEET_SIZE=6 by default, max 20)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LAB="${ROOT}/.lab"
IMAGE="vpnfleet-node:local"
NETWORK="vpnfleet"
SUBNET="172.28.0.0/24"
FLEET_SIZE="${FLEET_SIZE:-6}"
CANARY_COUNT="${CANARY_COUNT:-2}"   # how many nodes are upgraded first, alone
# Round-robin: 6 nodes = 1 per region, 20 nodes = ~3 per region.
REGIONS=(nl de sg us "fi" jp)

die() { echo "error: $*" >&2; exit 1; }

node_name() { printf 'vpn-%s-%02d' "${REGIONS[$(( ($1 - 1) % ${#REGIONS[@]} ))]}" "$1"; }
node_region() { echo "${REGIONS[$(( ($1 - 1) % ${#REGIONS[@]} ))]}"; }

ensure_key() {
  mkdir -p "${LAB}"
  if [[ ! -f "${LAB}/id_ed25519" ]]; then
    ssh-keygen -q -t ed25519 -N '' -C 'vpnfleet-lab' -f "${LAB}/id_ed25519"
  fi
}

up() {
  (( FLEET_SIZE >= 1 && FLEET_SIZE <= 20 )) || die "FLEET_SIZE must be 1..20"
  docker image inspect "${IMAGE}" >/dev/null 2>&1 || docker build -q -t "${IMAGE}" "${ROOT}/docker"
  docker network inspect "${NETWORK}" >/dev/null 2>&1 || docker network create --subnet "${SUBNET}" "${NETWORK}" >/dev/null
  ensure_key
  local pub; pub="$(cat "${LAB}/id_ed25519.pub")"

  for i in $(seq 1 "${FLEET_SIZE}"); do
    local name region canary=false
    name="$(node_name "$i")"; region="$(node_region "$i")"
    (( i <= CANARY_COUNT )) && canary=true   # first nodes (different regions) are canaries
    if docker inspect "${name}" >/dev/null 2>&1; then continue; fi
    docker run -d --name "${name}" --hostname "${name}" --network "${NETWORK}" \
      --ip "172.28.0.$((10 + i))" \
      --label fleet=vpnlab --label "fleet.region=${region}" --label "fleet.canary=${canary}" \
      --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw \
      --tmpfs /run --tmpfs /run/lock --tmpfs /tmp \
      --sysctl net.ipv4.ip_forward=1 --cap-add NET_ADMIN --cap-add SYS_ADMIN --security-opt seccomp=unconfined \
      "${IMAGE}" >/dev/null
  done

  # Bootstrap: an `ansible` user with the lab key and passwordless sudo.
  for c in $(docker ps -q --filter label=fleet=vpnlab); do
    docker exec "$c" bash -c "
      id ansible >/dev/null 2>&1 || useradd -m -s /bin/bash ansible
      install -d -m700 -o ansible -g ansible /home/ansible/.ssh
      echo '${pub}' > /home/ansible/.ssh/authorized_keys
      chown ansible:ansible /home/ansible/.ssh/authorized_keys; chmod 600 /home/ansible/.ssh/authorized_keys
      echo 'ansible ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/ansible; chmod 440 /etc/sudoers.d/ansible
      systemctl is-active --quiet ssh || systemctl start ssh"
  done
  echo "fleet up: $(docker ps -q --filter label=fleet=vpnlab | wc -l) nodes"
}

down() {
  local ids; ids="$(docker ps -aq --filter label=fleet=vpnlab)"
  # shellcheck disable=SC2086  # ids is a newline-separated list; word splitting is intended
  [[ -z "${ids}" ]] || docker rm -f ${ids} >/dev/null
  docker network rm "${NETWORK}" >/dev/null 2>&1 || true
  echo "fleet destroyed (lab key kept in .lab/, run 'make clean' to remove)"
}

status() {
  docker ps -a --filter label=fleet=vpnlab \
    --format 'table {{.Names}}\t{{.Label "fleet.region"}}\t{{.Label "fleet.canary"}}\t{{.Status}}'
}

case "${1:-}" in
  up) up ;; down) down ;; status) status ;;
  *) die "usage: $0 up|down|status" ;;
esac
