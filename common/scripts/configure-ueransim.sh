#!/usr/bin/env bash
# Runs on ran-vm. usage: configure-ueransim.sh <AMF_IP>
# Renders gNB/UE configs pointing the gNB (N2 and N3) at the given AMF address.
set -euo pipefail
export AMF_IP=${1:?AMF_IP}
export RAN_IP=$(ip -4 route get 1.1.1.1 | grep -o "src [0-9.]*" | cut -d" " -f2)
C=/opt/UERANSIM/config
sudo cp $C/open5gs-gnb.yaml $C/testbed-gnb.yaml
sudo -E yq -i '.ngapIp = strenv(RAN_IP) | .gtpIp = strenv(RAN_IP) |
       .amfConfigs = [{"address": strenv(AMF_IP), "port": 38412}]' $C/testbed-gnb.yaml
sudo cp $C/open5gs-ue.yaml $C/testbed-ue.yaml   # IMSI 999700000000001.., gNB on 127.0.0.1
echo "gNB -> AMF $AMF_IP (N2/N3 from $RAN_IP)"

# Readiness probe (measurements/probe-ready.sh): a second gNB on RLS address 127.0.0.2 and a
# dedicated UE (IMSI 999700000001000, the last provisioned subscriber), so probing never
# disturbs the main gNB/UE used for load or for the "existing session" in E6/E7.
sudo cp $C/testbed-gnb.yaml $C/testbed-probe-gnb.yaml
sudo yq -i '.nci = "0x000000020" | .linkIp = "127.0.0.2" | .gtpIp = "127.0.0.2"' $C/testbed-probe-gnb.yaml
sudo cp $C/testbed-ue.yaml $C/testbed-probe-ue.yaml
sudo yq -i '.supi = "imsi-999700000001000" | .gnbSearchList = ["127.0.0.2"]' $C/testbed-probe-ue.yaml
