#!/usr/bin/env bash
# Runs inside the VM that hosts NFs (cp-vm, upf-vm or cnf-host) (E2/E3/E4).
# usage: collect-resources.sh <seconds> <outdir>
# Containers are ordinary Linux processes on their host, so the same pidstat measures NFs in
# every scenario. Also samples the container runtime (dockerd, containerd, shims).
# -p ALL: list every matching process in every interval, also idle ones (pidstat omits
# processes with 0 % CPU in an interval otherwise).
DUR=${1:-60}; OUT=${2:-.}; mkdir -p "$OUT"; H=$(hostname)
free -m > "$OUT/free-start-$H.txt"
LC_ALL=C pidstat -h -u -r -p ALL -C 'open5gs|mongod|dockerd|containerd|systemd$|docker-proxy' 1 "$DUR" > "$OUT/pidstat-$H.txt" &
LC_ALL=C vmstat -n 1 "$DUR" > "$OUT/vmstat-$H.txt" &
wait
free -m > "$OUT/free-end-$H.txt"
df -m / > "$OUT/df-$H.txt"
