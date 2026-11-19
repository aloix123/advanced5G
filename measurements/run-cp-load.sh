#!/usr/bin/env bash
# Runs on ran-vm (E3/E5). N UEs register and set up a PDU session at once (burst).
# usage: run-cp-load.sh <num_ues> <outdir>
# UERANSIM's nr-ue accepts at most 512 UEs per process, so N > 500 is split over several
# processes with disjoint IMSI ranges (500 each). Completion is detected from the UE's NAS log
# ("PDU Session establishment is successful"), not from TUN interfaces, because UERANSIM's own
# TUN/routing setup is slow for hundreds of UEs (a traffic-generator limit, not the core).
# Writes n2.pcapng, gnb.log, ue.log, latency.csv (per-UE, from the N2 capture), burst.txt.
set -u; N=$1; OUT=$2; mkdir -p "$OUT"
U=/opt/UERANSIM/build; C=/opt/UERANSIM/config; D=$(dirname "$0")
sudo pkill -f "testbed-ue"; pkill -f "testbed-gnb.yaml"; sudo pkill tshark; sleep 1
sudo rm -f /tmp/n2.pcapng /tmp/ue-burst-*.log
sudo tshark -i any -f "sctp port 38412" -w /tmp/n2.pcapng -q >/dev/null 2>&1 &
sleep 2
$U/nr-gnb -c $C/testbed-gnb.yaml > "$OUT/gnb.log" 2>&1 &
for _ in $(seq 100); do grep -q "NG Setup procedure is successful" "$OUT/gnb.log" && break; sleep 0.05; done
TMO=$((30 + N / 4)); t0=$(date +%s.%N)
i=0; left=$N
while [ "$left" -gt 0 ]; do
  n=$(( left > 500 ? 500 : left )); cfg=$C/testbed-ue.yaml
  if [ $i -gt 0 ]; then
    cfg=/tmp/testbed-ue-burst$i.yaml; sudo cp $C/testbed-ue.yaml $cfg
    sudo yq -i ".supi = \"imsi-99970$(printf '%010d' $((1 + 500 * i)))\"" $cfg
  fi
  sudo $U/nr-ue -c $cfg -n "$n" > /tmp/ue-burst-$i.log 2>&1 &
  left=$((left - n)); i=$((i + 1))
done
while :; do
  ok=$(cat /tmp/ue-burst-*.log | grep -c "PDU Session establishment is successful")
  el=$(echo "$(date +%s.%N) - $t0" | bc)
  [ "$ok" -ge "$N" ] && break
  [ "$(echo "$el > $TMO" | bc)" = 1 ] && break
  sleep 0.1
done
tun=$(cat /tmp/ue-burst-*.log | grep -c "TUN interface")
echo "ues=$N sessions_ok=$ok burst_s=$el tun_up=$tun" | tee "$OUT/burst.txt"
sleep 2
sudo pkill -f "testbed-ue"; pkill -f "testbed-gnb.yaml"; sleep 1; sudo pkill -INT tshark; sleep 1
cat /tmp/ue-burst-*.log > "$OUT/ue.log"; sudo cp /tmp/n2.pcapng "$OUT/n2.pcapng"; sudo chmod 644 "$OUT/n2.pcapng"
python3 "$D/parse-ngap.py" "$OUT/n2.pcapng" > "$OUT/latency.csv" 2> "$OUT/parse.txt"
cat "$OUT/parse.txt"
