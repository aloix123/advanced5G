#!/usr/bin/env bash
# upf-vm (S1, VNF): Open5GS UPF + ogstun + N6 NAT. Runs as root.
source "$(dirname "$0")/../../common/provision/lib.sh"
apt_install bc curl sysstat tcpdump iptables iproute2 ca-certificates
install_yq
echo "net.ipv4.ip_forward=1" > /etc/sysctl.d/99-upf.conf
sysctl --system >/dev/null
# N6 NAT for the UE pool, re-applied on every boot by a oneshot unit
cat > /etc/systemd/system/upf-nat.service <<'UNIT'
[Unit]
Description=N6 NAT for the UE pool
After=network-online.target
[Service]
Type=oneshot
ExecStart=/bin/sh -c 'iptables -t nat -C POSTROUTING -s 10.45.0.0/16 ! -o ogstun -j MASQUERADE 2>/dev/null || iptables -t nat -A POSTROUTING -s 10.45.0.0/16 ! -o ogstun -j MASQUERADE'
RemainAfterExit=yes
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload; systemctl enable --now upf-nat
add_open5gs_ppa
apt_install open5gs-upf
dpkg-query -W 'open5gs-*'
