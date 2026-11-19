# measurements/lib.sh -- sourced on the Mac by measurements/experiments.sh
# Scenario abstraction: S1 = VNF (cp-vm + upf-vm, systemd), S2 = CNF (cnf-host, Docker Compose).
source "$REPO/scripts/env.sh"
M=$REPO/measurements
CF=$REPO/cnf/docker/docker-compose.yml

log() { echo "[$(date +%T)] $*" >&2; }
dc()  { vm cnf-host sudo docker compose -f "$CF" "$@"; }
ran() { vm ran-vm "$@"; }

core_vms() { case $1 in S1) echo "cp-vm upf-vm" ;; S2) echo "cnf-host" ;; esac; }
amf_ip()   { case $1 in S1) echo "$CP_IP" ;; S2) echo "$CNF_IP" ;; esac; }
nf_host()  {  # nf_host <scenario> <nf>
  case $1 in S1) [ "$2" = upf ] && echo upf-vm || echo cp-vm ;; S2) echo cnf-host ;; esac; }
other()    { [ "$1" = S1 ] && echo S2 || echo S1; }

# probe [timeout] -- seconds until a fresh UE gets a PDU session (runs on ran-vm)
probe() { ran bash "$M/probe-ready.sh" "${1:-300}"; }

# start_vms <vm...> -- start in parallel, return when all are up (Lima READY)
start_vms() { local v; for v in "$@"; do is_running "$v" || limactl start -y "$v" >/dev/null 2>&1 & done; wait; }
stop_vms()  { local v; for v in "$@"; do is_running "$v" && limactl stop "$v" >/dev/null 2>&1 & done; wait; }

# activate <S> -- only this scenario's core VMs run, UERANSIM points at it, core serves a UE
activate() {
  local s=$1
  log "activate $s"
  ran bash "$M/ue-session.sh" down
  stop_vms $(core_vms "$(other "$s")") ausf-vm
  start_vms $(core_vms "$s")
  refresh_ips
  [ "$s" = S2 ] && dc up -d >/dev/null 2>&1
  ran bash "$REPO/common/scripts/configure-ueransim.sh" "$(amf_ip "$s")" >/dev/null
  probe 300 >/dev/null || { log "core $s not ready"; return 1; }
}

newdir() {  # newdir <EXP> <S> -> creates results/<EXP>/<S>/<timestamp> and writes metadata
  local d=$REPO/results/$1/$2/$(date +%Y%m%dT%H%M%S)
  mkdir -p "$d"; metadata "$d" "$2"; echo "$d"
}

_meta_cache=""
metadata() {  # metadata <dir> <S>
  local f=$REPO/results/.metadata-$2.json
  if [ ! -s "$f" ] || [ -z "$_meta_cache" ]; then
    local o5gs
    if [ "$2" = S1 ]; then o5gs=$(vm cp-vm dpkg-query -W 'open5gs-*' 'mongodb-org-server'; vm upf-vm dpkg-query -W open5gs-upf)
    else o5gs=$(vm cnf-host sudo docker run --rm --entrypoint dpkg-query open5gs:local -W 'open5gs-*'; \
                vm cnf-host sudo docker image inspect mongo:8.0 --format '{{range .Config.Env}}{{println .}}{{end}}' | grep MONGO_VERSION); fi
    jq -n --arg scenario "$2" \
      --arg host "$(sysctl -n machdep.cpu.brand_string) / macOS $(sw_vers -productVersion) / $(($(sysctl -n hw.memsize)/1073741824)) GB" \
      --arg vmm "$(limactl --version) (vz, network lima:user-v2)" \
      --argjson vms "$(limactl list --json | jq -s -c '[.[] | {name, status, cpus, memory, disk}]')" \
      --arg open5gs "$(echo "$o5gs" | tr '\t\n' '=;')" \
      --arg ueransim "$(vm ran-vm sudo git -C /opt/UERANSIM describe --tags)" \
      --arg docker "$( [ "$2" = S2 ] && vm cnf-host sudo docker version --format '{{.Server.Version}}' || echo n/a)" \
      --arg guest_kernel "$(vm ran-vm uname -r)" \
      '{scenario:$scenario, host:$host, vmm:$vmm, vms:$vms, open5gs:$open5gs, ueransim:$ueransim, docker:$docker, guest_kernel:$guest_kernel}' > "$f"
    _meta_cache=1
  fi
  jq --arg date "$(date -u +%FT%TZ)" '. + {date:$date}' "$f" > "$1/metadata.json"
}

# Continuous ping through the existing UE session (E6/E7), on ran-vm.
# ping_start <file> <window_s>: line 1 of <file> = start epoch (ran-vm clock), then `ping -D` output.
ping_start() {
  ran bash -c "echo START \$(date +%s.%N) > $1; nohup ping -I uesimtun0 -D -i 0.1 -w $2 $DN_IP >> $1 2>&1 &"
}
# ping_stats <file> <window_s> -> "tx rx outage_s alive_at_end"
#   outage_s = longest interval without replies, window edges included
#   alive_at_end = 1 if a reply arrived in the last 3 s of the window (session survived/recovered)
ping_stats() {
  python3 - "$1" "$2" <<'PY'
import re, sys
txt = open(sys.argv[1]).read(); win = float(sys.argv[2])
t0 = float(re.search(r'^START (\d+\.\d+)', txt, re.M).group(1)); t1 = t0 + win
ts = [float(x) for x in re.findall(r'^\[(\d+\.\d+)\] \d+ bytes from', txt, re.M)]
m = re.search(r'(\d+) packets transmitted, (\d+) received', txt)
tx, rx = (int(m.group(1)), int(m.group(2))) if m else (0, len(ts))
pts = [t0] + ts + [t1]
outage = max(b - a for a, b in zip(pts, pts[1:]))
alive = 1 if ts and t1 - ts[-1] < 3.0 else 0
print(tx, rx, f"{outage:.2f}", alive)
PY
}
