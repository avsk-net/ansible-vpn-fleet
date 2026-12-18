# Lab "VPN node": Debian 12 + systemd + sshd, so Ansible sees a real host.
# Only the bare minimum is baked in. Everything else is installed by roles,
# so the second converge proves idempotency against a realistic starting state.
FROM debian:12-slim

ENV container=docker DEBIAN_FRONTEND=noninteractive

# NOTE: the apt package index (/var/lib/apt/lists) is deliberately kept. The apt module skips
# `apt update` when the lists dir looks recent (always true right after a CI image build), and an
# empty index then fails with "No package matching ...". Roles must not depend on timestamp luck.

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      systemd systemd-sysv dbus openssh-server python3 python3-apt sudo ca-certificates \
      iproute2 iputils-ping procps kmod \
 && rm -f /lib/systemd/system/multi-user.target.wants/* \
          /etc/systemd/system/*.wants/* \
          /lib/systemd/system/local-fs.target.wants/* \
          /lib/systemd/system/sockets.target.wants/*udev* \
          /lib/systemd/system/sockets.target.wants/*initctl* \
          /lib/systemd/system/sysinit.target.wants/systemd-tmpfiles-setup* \
 && mkdir -p /run/sshd \
 && systemctl enable ssh

# Throwaway lab key is injected at run time (see scripts/fleet.sh), never baked in.
STOPSIGNAL SIGRTMIN+3
VOLUME ["/sys/fs/cgroup"]
CMD ["/sbin/init"]
