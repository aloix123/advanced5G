#!/usr/bin/env bash
# Top-up after run-all.sh (see docs/results.md, "Campaign notes"):
#  - S1 E2 again (block-1 E2 ran before pidstat used `-p ALL`, so its RSS sums are incomplete)
#  - S1 capacity 700/900 (block-1 run hit UERANSIM's 512-UE-per-process limit before the fix)
#  - E4 on a freshly restarted core, both scenarios (checks the effect of left-over sessions)
set -u
cd "$(dirname "$0")/.."
X=measurements/experiments.sh
caffeinate -dims -w $$ &
bash $X S1 activate
bash $X S1 E4fresh 3
SETTLE=120 bash $X S1 E2 2
E3NAME=E5-capacity NLIST="700 900" bash $X S1 E3 1
bash $X S2 activate
bash $X S2 E4fresh 3
python3 analysis/summarize.py
echo "[$(date +%T)] top-up finished"
