#!/usr/bin/env bash
# Runs on ran-vm (has tshark). Regenerates latency.csv/parse.txt from every saved N2 capture
# with the current parse-ngap.py (derived data only; the raw n2.pcapng files are unchanged).
# usage: reparse-n2.sh <results_dir>...
D=$(dirname "$0")
for root in "$@"; do
  find "$root" -name n2.pcapng | sort | while read -r p; do
    o=$(dirname "$p")
    python3 "$D/parse-ngap.py" "$p" > "$o/latency.csv" 2> "$o/parse.txt"
  done
done
echo "reparsed"
