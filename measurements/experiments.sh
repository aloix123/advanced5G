#!/usr/bin/env bash
# Experiment runner (on the Mac). Implements E1-E7 of architecture.md section 11 for S1 and S2.
# usage: measurements/experiments.sh <S1|S2> <activate|E1|E2|E3|E4|E5|E6|E6host|E7> [runs]
# Env knobs: NLIST (E3 UE counts), FAULTS (E6), SETTLE (E2 idle settle seconds).
# The scenario must be active (`experiments.sh S1 activate`) before running an experiment.
set -u
cd "$(dirname "$0")/.." && REPO=$PWD && source measurements/lib.sh
S=${1:?S1|S2}; EXP=${2:?experiment}; RUNS=${3:-5}
el() { echo "$2 - $1" | bc; }   # el <t0> <t1>

# ---------- E1: deployment / startup / restart time (RQ2) ----------
E1() {
  local d; d=$(newdir E1-startup "$S"); local csv=$d/startup.csv r t0 t1 t2
  echo "scenario,variant,run,cmd_s,service_s" > "$csv"
  for r in $(seq "$RUNS"); do
    # (a) warm start of the whole core: S1 = boot both VMs, S2 = compose down/up (VM stays up)
    if [ "$S" = S1 ]; then
      stop_vms cp-vm upf-vm; sleep 5
      t0=$(now); ( start_vms cp-vm upf-vm; now > "$d/.vmready" ) &
      probe 600 >/dev/null; t2=$(now); wait; t1=$(cat "$d/.vmready")
    else
      dc down >/dev/null 2>&1; sleep 5
      t0=$(now); dc up -d >/dev/null 2>&1; t1=$(now); probe 600 >/dev/null; t2=$(now)
    fi
    echo "$S,core_start,$r,$(el "$t0" "$t1"),$(el "$t0" "$t2")" | tee -a "$csv"
    # (b) S2 only: boot of the cnf-host VM, containers restarted by the restart policy
    if [ "$S" = S2 ]; then
      stop_vms cnf-host; sleep 5
      t0=$(now); ( start_vms cnf-host; now > "$d/.vmready" ) &
      probe 600 >/dev/null; t2=$(now); wait; t1=$(cat "$d/.vmready")
      echo "$S,vm_boot,$r,$(el "$t0" "$t1"),$(el "$t0" "$t2")" | tee -a "$csv"
    fi
    # (c) single NF restart (AMF)
    sleep 5; t0=$(now)
    if [ "$S" = S1 ]; then vm cp-vm sudo systemctl restart open5gs-amfd; else dc restart amf >/dev/null 2>&1; fi
    t1=$(now); probe 300 >/dev/null; t2=$(now)
    echo "$S,amf_restart,$r,$(el "$t0" "$t1"),$(el "$t0" "$t2")" | tee -a "$csv"
  done
  rm -f "$d/.vmready"
}

# ---------- E2: resource footprint (RQ1) ----------
E2() {
  local d; d=$(newdir E2-resources "$S"); local r st o v
  ran bash "$M/ue-session.sh" down
  log "E2 settle ${SETTLE:-120}s"; sleep "${SETTLE:-120}"
  for r in $(seq "$RUNS"); do
    for st in idle cp200 up50M; do
      o=$d/$st/r$r; mkdir -p "$o"
      case $st in
        idle)  ran bash "$M/ue-session.sh" down ;;
        cp200) ran bash "$M/ue-session.sh" up 200 >/dev/null || log "cp200: not all UEs up" ;;
        up50M) ran bash "$M/ue-session.sh" up 1 >/dev/null
               ran bash -c "UE=\$(ip -4 -o addr show uesimtun0 | awk '{print \$4}' | cut -d/ -f1);
                 nohup iperf3 -c $DN_IP -B \$UE -u -b 50M -t 72 -J > /tmp/e2-iperf.json 2>&1 &" ;;
      esac
      sleep 5
      for v in $(core_vms "$S"); do vm "$v" bash "$M/collect-resources.sh" 60 "$o" & done
      bash "$M/host-collect.sh" 60 "$o/host.csv" &
      wait
      [ "$st" = up50M ] && { sleep 10; ran cp /tmp/e2-iperf.json "$o/iperf.json"; }
      [ "$st" = cp200 ] && ran grep -c "TUN interface" /tmp/ue.log > "$o/ues-up.txt"
      ran bash "$M/ue-session.sh" down; sleep 10
      log "E2 $S $st r$r done"
    done
  done
  # disk footprint
  {
    echo "== Mac-side allocated VM disk (du -k ~/.lima/<vm>/disk, sparse file)"
    for v in $(core_vms "$S"); do echo "$v $(du -k ~/.lima/$v/disk | cut -f1) KB"; done
    for v in $(core_vms "$S"); do echo "== df -m / ($v)"; vm "$v" df -m /; done
    if [ "$S" = S1 ]; then
      for v in cp-vm upf-vm; do echo "== installed packages ($v), KB"; vm "$v" dpkg-query -W -f '${Installed-Size}\t${Package}\n' 'open5gs*' 'mongodb*' 'libfreediameter*' 'libtalloc*' 2>/dev/null; done
    else
      echo "== docker image ls"; vm cnf-host sudo docker image ls
      echo "== docker system df"; vm cnf-host sudo docker system df
    fi
  } > "$d/disk.txt" 2>&1
}

# ---------- E3: control-plane latency vs number of UEs (RQ3) and capacity (RQ5) ----------
E3() {
  local d; d=$(newdir "${E3NAME:-E3-cp}" "$S"); local r n o v
  for r in $(seq "$RUNS"); do
    for n in ${NLIST:-1 10 50 100 200 500}; do
      o=$d/N$n/r$r
      for attempt in 1 2 3; do
        mkdir -p "$o"
        for v in $(core_vms "$S"); do vm "$v" bash "$M/collect-resources.sh" $((12 + n / 12)) "$o" >/dev/null 2>&1 & done
        sleep 1
        ran bash "$M/run-cp-load.sh" "$n" "$o" >/dev/null 2>&1
        wait
        log "E3 $S N=$n r$r: $(cat "$o/burst.txt") | $(cat "$o/parse.txt")"
        sleep 3
        # UERANSIM's gNB occasionally hangs right after start (no Initial UE Message on N2):
        # a traffic-generator failure, not a core result. Keep the data aside and repeat the run.
        grep -q "^0/0 UEs" "$o/parse.txt" || break
        log "E3 generator failure (no registrations on N2), attempt $attempt -> retry"
        mv "$o" "$o-genfail$attempt"
      done
    done
  done
}

# ---------- E4: user-plane throughput, latency, UPF CPU (RQ4) ----------
E4() {
  local d; d=$(newdir "${E4_DIRNAME:-E4-up}" "$S"); local r ph o h
  h=$(nf_host "$S" upf)
  for ph in base-rtt base-tcp base-udp; do ran bash "$M/run-up.sh" "$DN_IP" "$d/baseline" "$ph" 15; sleep 1; done
  ran bash "$M/ue-session.sh" up 1 >/dev/null || { log "E4: no UE session"; return 1; }
  for r in $(seq "$RUNS"); do
    o=$d/r$r; mkdir -p "$o"
    ran bash "$M/run-up.sh" "$DN_IP" "$o" rtt
    for ph in tcp udp; do
      vm "$h" bash "$M/collect-resources.sh" 15 "$o/res-$ph" >/dev/null 2>&1 &
      ran bash "$M/run-up.sh" "$DN_IP" "$o" "$ph" 15; wait; sleep 2
    done
    log "E4 $S r$r: $(jq -r '.end.sum_received.bits_per_second/1e6|floor' "$o/tcp.json") Mbit/s TCP"
  done
  ran bash "$M/ue-session.sh" down
}

# ---------- E5: scale-out of a stateless NF (AUSF) (RQ5) ----------
nrf_ausf_count() {
  if [ "$S" = S1 ]; then vm cp-vm curl -s --http2-prior-knowledge "http://127.0.0.10:7777/nnrf-nfm/v1/nf-instances?nf-type=AUSF"
  else dc exec -T nrf curl -s --http2-prior-knowledge "http://nrf:7777/nnrf-nfm/v1/nf-instances?nf-type=AUSF"; fi \
    | jq -r '._links.item | length' 2>/dev/null | grep -E '^[0-9]+$' || echo 0
}
ausf_auths() {  # "<instance> <count of nudm-handler log lines>" (one per UE authentication)
  if [ "$S" = S1 ]; then
    echo "ausf@cp-vm $(vm cp-vm sudo grep -c nudm-handler /var/log/open5gs/ausf.log)"
    echo "ausf@ausf-vm $(vm ausf-vm sudo grep -c nudm-handler /var/log/open5gs/ausf.log)"
  else
    for c in open5gs-ausf-1 open5gs-ausf-2; do echo "$c $(vm cnf-host sudo docker logs $c 2>&1 | grep -c nudm-handler)"; done
  fi
}
wait_ausf() { local i; for i in $(seq 600); do [ "$(nrf_ausf_count)" -eq "$1" ] && return 0; sleep 0.1; done; return 1; }
E5() {
  local d; d=$(newdir E5-scale "$S"); local csv=$d/scaleout.csv r t0 t1 t2 aip
  echo "scenario,run,unit_ready_s,nrf_registered_s" > "$csv"
  for r in $(seq "$RUNS"); do
    if [ "$S" = S1 ]; then
      stop_vms ausf-vm; wait_ausf 1; sleep 3
      t0=$(now); start_vms ausf-vm; aip=$(ip_of ausf-vm)
      vm ausf-vm sudo CP_IP="$CP_IP" AUSF_IP="$aip" bash "$REPO/vnf/scripts/configure-ausf-vm.sh"
      vm ausf-vm sudo systemctl start open5gs-ausfd; t1=$(now)
      wait_ausf 2; t2=$(now)
    else
      dc up -d --no-recreate --scale ausf=1 ausf >/dev/null 2>&1; wait_ausf 1; sleep 3
      t0=$(now); dc up -d --no-recreate --scale ausf=2 ausf >/dev/null 2>&1; t1=$(now)
      wait_ausf 2; t2=$(now)
    fi
    echo "$S,$r,$(el "$t0" "$t1"),$(el "$t0" "$t2")" | tee -a "$csv"
    if [ "$r" = 1 ]; then   # does the new instance receive traffic? 100 UEs register; count
      ausf_auths > "$d/ausf-before.txt"           # authentications handled per AUSF instance
      ran bash "$M/run-cp-load.sh" 100 "$d/traffic-split" >/dev/null 2>&1
      ausf_auths > "$d/ausf-after.txt"
    fi
    # scale back in
    if [ "$S" = S1 ]; then vm ausf-vm sudo systemctl stop open5gs-ausfd; stop_vms ausf-vm
    else dc up -d --no-recreate --scale ausf=1 ausf >/dev/null 2>&1; fi
    wait_ausf 1 || log "E5: AUSF count did not return to 1"
  done
}

# ---------- E6: resilience, NF crash (RQ6) ----------
E6() {
  local d; d=$(newdir E6-resilience "$S"); local csv=$d/resilience.csv r f o t0 t2 back W=30
  echo "scenario,fault,run,nf_back_s,service_s,ping_tx,ping_rx,outage_s,session_alive_end" > "$csv"
  for r in $(seq "$RUNS"); do
    for f in ${FAULTS:-amf smf upf}; do
      o=$d/$f/r$r; mkdir -p "$o"
      ran bash "$M/ue-session.sh" up 1 >/dev/null || { log "E6: no session"; continue; }
      ping_start "$o/ping.txt" $W; sleep 3
      t0=$(now)
      back=$(vm "$(nf_host "$S" "$f")" sudo bash "$M/fault-nf.sh" "$f")
      probe 120 >/dev/null; t2=$(now)
      sleep "$(echo "$W - 2 - ($t2 - $t0)" | bc | awk '{print ($1 > 0) ? $1 : 0}')"; sleep 2
      read -r tx rx out alive <<<"$(ping_stats "$o/ping.txt" $W)"
      echo "$S,${f}_crash,$r,$back,$(el "$t0" "$t2"),$tx,$rx,$out,$alive" | tee -a "$csv"
      ran bash "$M/ue-session.sh" down; sleep 5
    done
  done
}

# ---------- E6 (host part): VM failure = power off, then start (RQ6) ----------
E6host() {
  local d; d=$(newdir E6-hostfail "$S"); local csv=$d/hostfail.csv r v o t0 t2 W=90
  echo "scenario,fault,run,service_s,ping_tx,ping_rx,outage_s,session_alive_end" > "$csv"
  local victims; [ "$S" = S1 ] && victims="cp-vm upf-vm" || victims="cnf-host"
  for r in $(seq "$RUNS"); do
    for v in $victims; do
      o=$d/$v/r$r; mkdir -p "$o"
      ran bash "$M/ue-session.sh" up 1 >/dev/null || { log "E6host: no session"; continue; }
      ping_start "$o/ping.txt" $W; sleep 3
      t0=$(now); limactl stop -f "$v" >/dev/null 2>&1
      ( start_vms "$v" ) & probe 600 >/dev/null; t2=$(now); wait
      sleep "$(echo "$W - ($t2 - $t0)" | bc | awk '{print ($1 > 0) ? $1 : 0}')"; sleep 2
      read -r tx rx out alive <<<"$(ping_stats "$o/ping.txt" $W)"
      echo "$S,${v}_poweroff,$r,$(el "$t0" "$t2"),$tx,$rx,$out,$alive" | tee -a "$csv"
      ran bash "$M/ue-session.sh" down; sleep 5
    done
  done
}

# ---------- E7: configuration change of one NF (AMF) (RQ2/RQ7) ----------
E7() {
  local d; d=$(newdir E7-config "$S"); local csv=$d/config-change.csv r o t0 t1 t2 W=20 name
  echo "scenario,run,apply_s,service_s,ping_tx,ping_rx,outage_s,session_alive_end" > "$csv"
  for r in $(seq "$RUNS"); do
    o=$d/r$r; mkdir -p "$o"; name="advanced5G-$r"
    ran bash "$M/ue-session.sh" up 1 >/dev/null || { log "E7: no session"; continue; }
    ping_start "$o/ping.txt" $W; sleep 3
    t0=$(now)
    if [ "$S" = S1 ]; then
      vm cp-vm sudo bash -c "yq -i '.amf.network_name.full = \"$name\"' /etc/open5gs/amf.yaml && systemctl restart open5gs-amfd"
    else
      vm cnf-host sudo yq -i ".amf.network_name.full = \"$name\"" "$REPO/cnf/configs/docker/amf.yaml"
      dc restart amf >/dev/null 2>&1
    fi
    t1=$(now); probe 120 >/dev/null; t2=$(now)
    sleep "$(echo "$W - ($t2 - $t0)" | bc | awk '{print ($1 > 0) ? $1 : 0}')"; sleep 2
    read -r tx rx out alive <<<"$(ping_stats "$o/ping.txt" $W)"
    echo "$S,$r,$(el "$t0" "$t1"),$(el "$t0" "$t2"),$tx,$rx,$out,$alive" | tee -a "$csv"
    ran bash "$M/ue-session.sh" down; sleep 3
  done
  # restore the default network name
  if [ "$S" = S1 ]; then vm cp-vm sudo bash -c "yq -i '.amf.network_name.full = \"Open5GS\"' /etc/open5gs/amf.yaml && systemctl restart open5gs-amfd"
  else vm cnf-host sudo yq -i '.amf.network_name.full = "Open5GS"' "$REPO/cnf/configs/docker/amf.yaml"; dc restart amf >/dev/null 2>&1; fi
  probe 120 >/dev/null
}

# ---------- E4 on a freshly restarted core (no PDU sessions left over from E3 bursts) ----------
E4fresh() {
  if [ "$S" = S1 ]; then
    vm upf-vm sudo systemctl restart open5gs-upfd
    vm cp-vm sudo systemctl restart open5gs-nrfd open5gs-scpd; sleep 2
    vm cp-vm sudo systemctl restart open5gs-amfd open5gs-smfd open5gs-ausfd open5gs-udmd open5gs-udrd open5gs-pcfd open5gs-nssfd open5gs-bsfd
  else
    dc restart >/dev/null 2>&1
  fi
  probe 300 >/dev/null; sleep 30
  local base=$REPO/results/E4-up; E4_DIRNAME=E4-up-fresh E4
}

case $EXP in
  activate) activate "$S" ;;
  E1|E2|E3|E4|E4fresh|E5|E6|E6host|E7) refresh_ips; "$EXP" ;;
  *) echo "unknown experiment $EXP" >&2; exit 1 ;;
esac
