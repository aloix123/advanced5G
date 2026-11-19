#!/usr/bin/env bash
# dn-vm: iperf3 server standing in for the Data Network (N6 side). Runs as root.
source "$(dirname "$0")/lib.sh"
apt_install iperf3 sysstat
cat > /etc/systemd/system/iperf3-server.service <<'UNIT'
[Unit]
Description=iperf3 server (Data Network endpoint)
After=network-online.target
[Service]
ExecStart=/usr/bin/iperf3 -s
Restart=always
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now iperf3-server
systemctl is-active iperf3-server
