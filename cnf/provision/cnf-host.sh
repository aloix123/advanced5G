#!/usr/bin/env bash
# cnf-host (S2, CNF): Docker Engine + Compose v2, SCTP module. Runs as root.
source "$(dirname "$0")/../../common/provision/lib.sh"
apt_install bc curl jq sysstat tcpdump iptables ca-certificates
install_yq
command -v docker >/dev/null || curl -fsSL https://get.docker.com | sh
usermod -aG docker "${SUDO_USER:-$(logname 2>/dev/null || echo ubuntu)}" || true
modprobe sctp && echo sctp > /etc/modules-load.d/sctp.conf
lsmod | grep -w sctp
docker version --format '{{.Server.Version}}'
docker compose version
