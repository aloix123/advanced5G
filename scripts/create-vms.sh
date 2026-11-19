#!/usr/bin/env bash
# usage: scripts/create-vms.sh <vm> [<vm> ...]     (run on the Mac, from the repo root)
# Creates, starts and provisions testbed VMs with Lima (Apple Virtualization.framework).
# Sizing follows architecture.md section 4. Timings are appended to
# results/E1-startup/provisioning.csv (RQ2, "provisioning from nothing").
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh

spec() {  # prints: cpus memGiB diskGiB provision-script
  case $1 in
    ran-vm)   echo "2 2 15 common/provision/ran-vm.sh" ;;
    dn-vm)    echo "1 1 5  common/provision/dn-vm.sh" ;;
    cp-vm)    echo "2 3 15 vnf/provision/cp-vm.sh" ;;
    upf-vm)   echo "1 1 10 vnf/provision/upf-vm.sh" ;;
    ausf-vm)  echo "1 1 10 vnf/provision/ausf-vm.sh" ;;
    cnf-host) echo "3 4 30 cnf/provision/cnf-host.sh" ;;
    *) echo "unknown VM $1" >&2; return 1 ;;
  esac
}

CSV=$REPO/results/E1-startup/provisioning.csv
mkdir -p "$(dirname "$CSV")"
[ -f "$CSV" ] || echo "vm,create_s,boot_s,provision_s,total_s,date" > "$CSV"

for name in "$@"; do
  read -r cpus mem disk prov <<<"$(spec "$name")"
  t0=$(date +%s)
  if ! limactl list -q 2>/dev/null | grep -qx "$name"; then
    limactl create -y --name "$name" --cpus "$cpus" --memory "$mem" --disk "$disk" \
      --vm-type vz --network lima:user-v2 --mount-only "$REPO:w" --containerd none \
      template:ubuntu-22.04 >/dev/null 2>&1
  fi
  t1=$(date +%s)
  limactl start -y "$name" >/dev/null 2>&1
  t2=$(date +%s)
  mkdir -p "$REPO/results/setup-logs"
  vm "$name" sudo REPO="$REPO" bash "$REPO/$prov" > "$REPO/results/setup-logs/provision-$name.log" 2>&1
  t3=$(date +%s)
  echo "$name,$((t1-t0)),$((t2-t1)),$((t3-t2)),$((t3-t0)),$(date -u +%FT%TZ)" >> "$CSV"
  echo "== $name ready in $((t3-t0)) s"
done
