#!/usr/bin/env bash
# Runs on ran-vm (E4 baseline): same tests ran-vm -> dn-vm WITHOUT the 5G tunnel.
# usage: run-baseline.sh <DN_IP> <outdir> [seconds]
set -u; DN_IP=$1; OUT=$2; T=${3:-15}; mkdir -p "$OUT"
ping -c 200 -i 0.05 -q "$DN_IP"                  > "$OUT/rtt.txt" 2>&1
iperf3 -c "$DN_IP" -t "$T" -J                    > "$OUT/tcp.json"
sleep 1
iperf3 -c "$DN_IP" -u -b 50M -t "$T" -J          > "$OUT/udp-50M.json"
