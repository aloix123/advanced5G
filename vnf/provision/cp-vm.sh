#!/usr/bin/env bash
# cp-vm (S1, VNF): Open5GS control-plane NFs + MongoDB 8.0 as systemd services. Runs as root.
source "$(dirname "$0")/../../common/provision/lib.sh"
apt_install bc gnupg curl jq sysstat tcpdump ca-certificates
install_yq
curl -fsSL https://www.mongodb.org/static/pgp/server-8.0.asc | gpg --yes -o /usr/share/keyrings/mongodb-server-8.0.gpg --dearmor
echo "deb [ arch=amd64,arm64 signed-by=/usr/share/keyrings/mongodb-server-8.0.gpg ] https://repo.mongodb.org/apt/ubuntu jammy/mongodb-org/8.0 multiverse" \
  > /etc/apt/sources.list.d/mongodb-org-8.0.list
add_open5gs_ppa
apt_install mongodb-org open5gs-nrf open5gs-scp open5gs-amf open5gs-smf open5gs-ausf \
  open5gs-udm open5gs-udr open5gs-pcf open5gs-nssf open5gs-bsf
systemctl enable --now mongod
dpkg-query -W 'open5gs-*' 'mongodb-org-server'
