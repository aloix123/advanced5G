#!/usr/bin/env bash
# ausf-vm (S1 scale-out, E5): one extra VM running only an AUSF instance. Runs as root.
source "$(dirname "$0")/../../common/provision/lib.sh"
apt_install curl ca-certificates
install_yq
add_open5gs_ppa
apt_install open5gs-ausf
systemctl disable --now open5gs-ausfd   # started by the scale-out experiment, not at boot
dpkg-query -W 'open5gs-*'
