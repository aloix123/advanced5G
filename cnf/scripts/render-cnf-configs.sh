#!/usr/bin/env bash
# Runs on cnf-host. usage: render-cnf-configs.sh docker <HOST_IP>
# Starts from the image's own default configs, so CNF configs come from exactly the same
# Open5GS version as the image (and as the VNF packages).
set -euo pipefail
MODE=${1:?docker}; export HOST_IP=${2:?host IP}
OUT=$(cd "$(dirname "$0")/.." && pwd)/configs/$MODE
IMG=open5gs:local
SBI_NFS="nrf scp amf smf ausf udm udr pcf nssf bsf"
mkdir -p "$OUT"

for nf in $SBI_NFS upf; do
  docker run --rm --entrypoint cat $IMG /etc/open5gs/$nf.yaml > "$OUT/$nf.yaml"
  yq -i 'del(.logger.file)' "$OUT/$nf.yaml"            # log to stdout/stderr
done

for nf in $SBI_NFS; do
  f=$OUT/$nf.yaml
  # SBI server on eth0, advertised to the NRF under the Compose service name
  yq -i ".$nf.sbi.server = [{\"dev\": \"eth0\", \"advertise\": \"$nf\", \"port\": 7777}]" "$f"
  if [ "$nf" = scp ]; then
    yq -i '.scp.sbi.client.nrf = [{"uri": "http://nrf:7777"}]' "$f"
  elif [ "$nf" != nrf ]; then
    yq -i ".$nf.sbi.client.scp = [{\"uri\": \"http://scp:7777\"}]" "$f"
  fi
  if yq -e 'has("db_uri")' "$f" >/dev/null 2>&1; then
    yq -i '.db_uri = "mongodb://mongodb/open5gs"' "$f"
  fi
done

yq -i '.amf.metrics.server = [{"address": "0.0.0.0", "port": 9090}]' "$OUT/amf.yaml"
yq -i '.smf.metrics.server = [{"address": "0.0.0.0", "port": 9091}]' "$OUT/smf.yaml"
yq -i '.pcf.metrics.server = [{"address": "0.0.0.0", "port": 9092}]' "$OUT/pcf.yaml"
yq -i '.upf.metrics.server = [{"address": "0.0.0.0", "port": 9093}]' "$OUT/upf.yaml"
yq -i '.amf.security.ciphering_order = ["NEA0", "NEA1", "NEA2"]'      "$OUT/amf.yaml"
yq -i '.smf.pfcp.server = [{"dev": "eth0"}]'                           "$OUT/smf.yaml"
yq -i '.amf.ngap.server = [{"dev": "eth0"}]'                           "$OUT/amf.yaml"
yq -i '.smf.pfcp.client.upf = [{"address": "upf"}]'                    "$OUT/smf.yaml"
yq -i '.upf.pfcp.server = [{"dev": "eth0"}]'                           "$OUT/upf.yaml"
# gNB must send N3 traffic to the published port on the host, not to the container IP
yq -i '.upf.gtpu.server = [{"dev": "eth0", "advertise": strenv(HOST_IP)}]' "$OUT/upf.yaml"
echo "configs written to $OUT"
