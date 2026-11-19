#!/usr/bin/env bash
# Runs on cp-vm as root. usage: CP_IP=.. UPF_IP=.. configure-cp.sh
set -euo pipefail
: "${CP_IP:?}" "${UPF_IP:?}"
C=/etc/open5gs
[ -d $C/orig ] || { mkdir -p $C/orig; cp $C/*.yaml $C/orig/; }   # keep pristine package configs
cp $C/orig/*.yaml $C/
export CP_IP UPF_IP
# N2: AMF listens on the VM's external address
yq -i '.amf.ngap.server = [{"address": strenv(CP_IP)}]' $C/amf.yaml
# N4: SMF PFCP server on the external address, remote UPF as PFCP peer
yq -i '.smf.pfcp.server = [{"address": strenv(CP_IP)}]' $C/smf.yaml
yq -i '.smf.pfcp.client.upf = [{"address": strenv(UPF_IP)}]' $C/smf.yaml
# Metrics reachable from outside, fixed ports shared by all scenarios
yq -i '.amf.metrics.server = [{"address": strenv(CP_IP), "port": 9090}]' $C/amf.yaml
yq -i '.smf.metrics.server = [{"address": strenv(CP_IP), "port": 9091}]' $C/smf.yaml
yq -i '.pcf.metrics.server = [{"address": strenv(CP_IP), "port": 9092}]' $C/pcf.yaml
# Null ciphering first, so NAS can be decoded in captures (lab only)
yq -i '.amf.security.ciphering_order = ["NEA0", "NEA1", "NEA2"]' $C/amf.yaml
# E5 scale-out: SCP also reachable on the external address (extra SBI listener), so an AUSF
# in another VM can register (via SCP -> NRF) and reach UDM (via SCP)
yq -i '.scp.sbi.server += [{"address": strenv(CP_IP), "port": 7777}]' $C/scp.yaml
systemctl restart open5gs-nrfd open5gs-scpd
sleep 2
systemctl restart open5gs-amfd open5gs-smfd open5gs-ausfd open5gs-udmd \
  open5gs-udrd open5gs-pcfd open5gs-nssfd open5gs-bsfd
systemctl is-active open5gs-{nrf,scp,amf,smf,ausf,udm,udr,pcf,nssf,bsf}d | tr '\n' ' '; echo
