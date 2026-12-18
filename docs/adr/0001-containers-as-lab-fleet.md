# 0001 - Systemd containers as the lab fleet
**Status:** accepted

## Context
The project must be reproducible by anyone in one command, cost nothing, and still exercise
real Ansible behaviour (apt, systemd, sshd, nftables).

## Options
1. Cloud VMs: realistic, but costs money and needs credentials. Not one-command.
2. Vagrant/libvirt VMs: realistic, but heavy (RAM, nested virt) and slow to iterate.
3. Docker containers with systemd + sshd: light, fast, scriptable, good enough for config management.

## Decision
Option 3. A Debian 12 image with systemd and sshd; the controller connects over real SSH.

## Consequences
Kernel-bound features (auditd, chrony, sysctl in a netns) cannot be tested and are skipped in
containers. WireGuard works because the host kernel provides the module. The README lists
every skip so nothing is hidden.
