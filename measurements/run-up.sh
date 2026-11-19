#!/usr/bin/env bash
# Runs on ran-vm (E4). One user-plane test phase through the UE's tunnel (uesimtun0),
# or without the tunnel when phase is prefixed with "base-" (ran-vm -> dn-vm directly).
# usage: run-up.sh <DN_IP> <outdir> <rtt|tcp|udp|base-rtt|base-tcp|base-udp> [seconds]
set -u; DN_IP=$1; OUT=$2; PH=$3; T=${4:-15}; mkdir -p "$OUT"
UE_IP=$(ip -4 -o addr show uesimtun0 2>/dev/null | awk '{print $4}' | cut -d/ -f1)
case $PH in
  rtt)      ping -I uesimtun0 -c 200 -i 0.05 -q "$DN_IP"   > "$OUT/rtt.txt" 2>&1 ;;
  tcp)      iperf3 -c "$DN_IP" -B "$UE_IP" -t "$T" -J       > "$OUT/tcp.json" ;;
  udp)      iperf3 -c "$DN_IP" -B "$UE_IP" -u -b 50M -t "$T" -J > "$OUT/udp-50M.json" ;;
  base-rtt) ping -c 200 -i 0.05 -q "$DN_IP"                  > "$OUT/rtt.txt" 2>&1 ;;
  base-tcp) iperf3 -c "$DN_IP" -t "$T" -J                    > "$OUT/tcp.json" ;;
  base-udp) iperf3 -c "$DN_IP" -u -b 50M -t "$T" -J          > "$OUT/udp-50M.json" ;;
esac
