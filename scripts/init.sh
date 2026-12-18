#!/usr/bin/env bash
# Generate every secret this lab needs. Nothing generated here is ever committed.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LAB="${ROOT}/.lab"; GV="${ROOT}/inventory/group_vars/vpn_nodes"
cd "${ROOT}"   # ansible.cfg (vault_password_file) is resolved relative to the repo root
mkdir -p "${LAB}"

[[ -f "${LAB}/vault_pass" ]] || { head -c 24 /dev/urandom | base64 > "${LAB}/vault_pass"; chmod 600 "${LAB}/vault_pass"; }

if [[ ! -f "${GV}/vault.yml" ]]; then
  psk="$(openssl rand -base64 32)"; pw="$(openssl rand -base64 18 | tr -d '/+=')"
  printf -- '---\nvault_node_exporter_password: "%s"\nvault_wireguard_preshared_key: "%s"\n' "${pw}" "${psk}" > "${GV}/vault.yml"
  ansible-vault encrypt "${GV}/vault.yml" >/dev/null
  echo "created encrypted ${GV#"${ROOT}"/}/vault.yml"
fi

# Two demo VPN clients. Private keys stay in .lab/ (gitignored); public keys go into peers.yml.
# X25519 keypairs are generated with python-cryptography (already an ansible dependency),
# so the controller does not need wireguard-tools installed.
if [[ ! -f "${GV}/peers.yml" ]]; then
  python3 - "${LAB}" "${GV}/peers.yml" <<'PY'
import base64, sys
from cryptography.hazmat.primitives import serialization as s
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
lab, out = sys.argv[1:3]
lines = ["---", "wireguard_peers:"]
for n in (1, 2):
    k = X25519PrivateKey.generate()
    raw = lambda b: base64.b64encode(b).decode()
    priv = raw(k.private_bytes(s.Encoding.Raw, s.PrivateFormat.Raw, s.NoEncryption()))
    pub = raw(k.public_key().public_bytes(s.Encoding.Raw, s.PublicFormat.Raw))
    open(f"{lab}/client{n}.key", "w").write(priv + "\n")
    lines.append(f'  - {{name: client{n}, public_key: "{pub}", allowed_ip: "10.200.0.{n}/32"}}')
open(out, "w").write("\n".join(lines) + "\n")
PY
  chmod 600 "${LAB}"/client*.key
  echo "created demo peers in ${GV#"${ROOT}"/}/peers.yml"
fi
