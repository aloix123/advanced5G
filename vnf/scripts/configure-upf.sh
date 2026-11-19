#!/usr/bin/env bash
# Runs on upf-vm as root. usage: UPF_IP=.. configure-upf.sh
set -euo pipefail
: "${UPF_IP:?}"
C=/etc/open5gs
[ -f $C/upf.yaml.orig ] || cp $C/upf.yaml $C/upf.yaml.orig
cp $C/upf.yaml.orig $C/upf.yaml
export UPF_IP
yq -i '.upf.pfcp.server = [{"address": strenv(UPF_IP)}]' $C/upf.yaml
yq -i '.upf.gtpu.server = [{"address": strenv(UPF_IP)}]' $C/upf.yaml
yq -i '.upf.metrics.server = [{"address": strenv(UPF_IP), "port": 9093}]' $C/upf.yaml
systemctl restart open5gs-upfd
sleep 1
ip -br addr show ogstun      # expect 10.45.0.1/16
