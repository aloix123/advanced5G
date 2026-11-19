# scripts/env.sh -- source me on the Mac from the repository root: `source scripts/env.sh`
# Works in zsh and bash 3.2 (macOS default).
# VM manager: Lima (limactl), network "lima:user-v2" (rootless virtual switch, 192.168.104.0/24).
# The repository is mounted read-write at the SAME path inside every VM, so $REPO is valid
# on the Mac and in every guest.

if [ -z "${REPO:-}" ] || [ ! -f "$REPO/architecture.md" ]; then
  REPO=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
fi
export REPO

# vm <name> <cmd...>  -- run a command inside a VM (non-interactive)
vm() { local n=$1; shift; limactl shell --workdir / "$n" -- "$@"; }

# is_running <name>
is_running() { [ "$(limactl list --format '{{.Status}}' "$1" 2>/dev/null)" = Running ]; }

# ip_of <name>  -- IPv4 address of the VM on the shared testbed network (source of the default route)
ip_of() {
  is_running "$1" || return 0
  vm "$1" sh -c "ip -4 route get 1.1.1.1 | grep -o 'src [0-9.]*' | cut -d' ' -f2"
}

# now -- epoch seconds with milliseconds
now() { python3 -c 'import time; print(f"{time.time():.3f}")'; }

refresh_ips() {
  RAN_IP=$(ip_of ran-vm); DN_IP=$(ip_of dn-vm)
  CP_IP=$(ip_of cp-vm); UPF_IP=$(ip_of upf-vm); CNF_IP=$(ip_of cnf-host)
  export RAN_IP DN_IP CP_IP UPF_IP CNF_IP
}
refresh_ips
