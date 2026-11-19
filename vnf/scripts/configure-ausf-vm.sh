#!/usr/bin/env bash
# Runs on ausf-vm as root (E5 scale-out). usage: CP_IP=.. AUSF_IP=.. configure-ausf-vm.sh
set -euo pipefail
: "${CP_IP:?}" "${AUSF_IP:?}"
C=/etc/open5gs
[ -f $C/ausf.yaml.orig ] || cp $C/ausf.yaml $C/ausf.yaml.orig
cp $C/ausf.yaml.orig $C/ausf.yaml
export CP_IP AUSF_IP
yq -i '.ausf.sbi.server = [{"address": strenv(AUSF_IP), "port": 7777}]' $C/ausf.yaml
yq -i '.ausf.sbi.client = {"scp": [{"uri": "http://" + strenv(CP_IP) + ":7777"}]}' $C/ausf.yaml
