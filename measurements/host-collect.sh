#!/usr/bin/env bash
# Runs on the Mac (E2). Host-level cost of each VM: CPU % and memory of the
# com.apple.Virtualization.VirtualMachine process that backs it (mapped to the Lima
# instance through its open disk image), sampled every second with `top`.
# mem = top's MEM column = physical footprint (includes compressed pages; RSS does not,
# and macOS compresses idle guest memory, so RSS alone is misleading).
# usage: host-collect.sh <seconds> <out.csv>
DUR=${1:-60}; OUT=${2:?out.csv}
map=""
for p in $(pgrep -f com.apple.Virtualization.VirtualMachine); do
  name=$(lsof -p "$p" 2>/dev/null | grep -o '\.lima/[^/]*/' | head -1 | cut -d/ -f2)
  [ -n "$name" ] && map="$map $p:$name"
done
echo "sample,vm,pid,mem_mb,cpu_pct" > "$OUT"
top -l $((DUR + 1)) -s 1 -stats pid,mem,cpu | awk -v map="$map" '
  BEGIN { n = split(map, a, " "); for (i = 1; i <= n; i++) { split(a[i], kv, ":"); vm[kv[1]] = kv[2] } }
  /^Processes:/ { s++ }
  ($1 in vm) && s > 1 {                       # skip sample 1 (CPU% needs a previous sample)
    m = $2; u = substr(m, length(m)); gsub(/[^0-9.]/, "", m)
    mb = (u == "G") ? m * 1024 : (u == "K") ? m / 1024 : (u == "B") ? m / 1048576 : m
    printf "%d,%s,%s,%.1f,%s\n", s - 1, vm[$1], $1, mb, $3 }' >> "$OUT"
