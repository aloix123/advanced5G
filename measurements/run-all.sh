#!/usr/bin/env bash
# Full measurement campaign for S1 (VNF) and S2 (CNF/Docker), run on the Mac from the repo root.
# Scenarios are interleaved in two blocks with ABBA order (S1,S2 | S2,S1) to spread thermal and
# time-of-day drift over both; each block contributes half of the repetitions.
# usage: measurements/run-all.sh [blocks]        (default 2; ~50 min per scenario per block)
set -u
cd "$(dirname "$0")/.."
X=measurements/experiments.sh
BLOCKS=${1:-2}
caffeinate -dims -w $$ &          # keep the Mac awake while this script runs

campaign() {
  local S=$1
  bash $X "$S" activate || return 1
  SETTLE=120 bash $X "$S" E2 2                       # RQ1: idle / 200 UEs / 50 Mbit/s, 60 s each
  bash $X "$S" E1 5                                  # RQ2: core start, (S2) VM boot, AMF restart
  NLIST="1 10 50 100 200 500" bash $X "$S" E3 5      # RQ3: control-plane latency vs UEs
  E3NAME=E5-capacity NLIST="700 900" bash $X "$S" E3 1   # RQ5: capacity
  bash $X "$S" E4 5                                  # RQ4: user plane
  bash $X "$S" E5 3                                  # RQ5: AUSF scale-out
  FAULTS="amf smf upf" bash $X "$S" E6 5             # RQ6: NF crash
  bash $X "$S" E6host 2                              # RQ6: VM power-off
  bash $X "$S" E7 3                                  # RQ2/RQ7: config change
}

for b in $(seq "$BLOCKS"); do
  if [ $((b % 2)) = 1 ]; then order="S1 S2"; else order="S2 S1"; fi
  for S in $order; do
    echo "[$(date +%T)] ===== block $b scenario $S ====="
    campaign "$S"
  done
done
python3 analysis/summarize.py
echo "[$(date +%T)] campaign finished"
