#!/usr/bin/env bash
# ran-vm: UERANSIM (gNB + UEs) and measurement tools. Runs as root.
source "$(dirname "$0")/lib.sh"
apt_install bc make gcc g++ cmake git libsctp-dev lksctp-tools iproute2 iperf3 sysstat jq \
  python3 python3-pandas curl ca-certificates
install_yq
echo "wireshark-common wireshark-common/install-setuid boolean true" | debconf-set-selections
apt-get install -y -qq tshark
if [ ! -x /opt/UERANSIM/build/nr-ue ]; then
  rm -rf /opt/UERANSIM
  git clone -q https://github.com/aligungr/UERANSIM /opt/UERANSIM
  cd /opt/UERANSIM && git checkout -q "$(git describe --tags --abbrev=0)"
  make -j"$(nproc)" >/tmp/ueransim-build.log 2>&1
fi
ls /opt/UERANSIM/build
git -C /opt/UERANSIM describe --tags
