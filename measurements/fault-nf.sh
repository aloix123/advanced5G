#!/usr/bin/env bash
# Runs on the VM that hosts the NF (cp-vm / upf-vm / cnf-host), as root (E6).
# Kills the NF process with SIGKILL (a crash) and waits until the supervisor (systemd or the
# Docker restart policy) has a NEW process running. Prints: seconds until the new process exists.
# usage: fault-nf.sh <nf>     e.g. fault-nf.sh amf
nf=${1:?nf}; p=open5gs-${nf}d
old=$(pgrep -x "$p" | head -1); [ -n "$old" ] || { echo "no $p running" >&2; exit 1; }
t0=$(date +%s.%N); kill -9 "$old"
while :; do
  new=$(pgrep -x "$p" | head -1)
  [ -n "$new" ] && [ "$new" != "$old" ] && break
  sleep 0.02
done
echo "$(date +%s.%N) - $t0" | bc
