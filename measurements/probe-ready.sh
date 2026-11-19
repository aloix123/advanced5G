#!/usr/bin/env bash
# Runs on ran-vm. Blocks until the core gives a fresh UE a PDU session (registration + session).
# usage: probe-ready.sh [timeout_s]    prints elapsed seconds; exit 1 on timeout.
# Uses its own gNB (RLS 127.0.0.2) and IMSI ...1000, and kills only its own processes.
U=/opt/UERANSIM/build; C=/opt/UERANSIM/config; TMO=${1:-600}
t0=$(date +%s.%N)
el() { echo "$(date +%s.%N) - $t0" | bc; }
stop() { sudo pkill -f testbed-probe-ue.yaml; pkill -f testbed-probe-gnb.yaml; } 2>/dev/null
trap stop EXIT
while :; do
  stop; sleep 0.1
  $U/nr-gnb -c $C/testbed-probe-gnb.yaml > /tmp/probe-gnb.log 2>&1 &
  for _ in $(seq 40); do grep -q "NG Setup procedure is successful" /tmp/probe-gnb.log && break; sleep 0.05; done
  if grep -q "NG Setup procedure is successful" /tmp/probe-gnb.log; then
    sudo timeout 6 $U/nr-ue -c $C/testbed-probe-ue.yaml > /tmp/probe-ue.log 2>&1 &
    for _ in $(seq 120); do grep -q "TUN interface" /tmp/probe-ue.log && break; sleep 0.05; done
    grep -q "TUN interface" /tmp/probe-ue.log && { el; exit 0; }
  fi
  [ "$(echo "$(el) > $TMO" | bc)" = 1 ] && { echo "timeout"; exit 1; }
  sleep 0.2
done
