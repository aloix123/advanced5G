# Testbed: setup and how to run the experiments (S1 and S2)

This is the runbook for the testbed actually built from [architecture.md](../architecture.md):
scenario **S1** (VNF – Virtualized Network Functions in VMs) and **S2** (CNF – Containerized
Network Functions on Docker Compose).

Acronyms: 5GC (5G Core), NF (Network Function), AMF (Access and Mobility Management Function),
SMF (Session Management Function), UPF (User Plane Function), NRF (NF Repository Function),
SCP (Service Communication Proxy), AUSF (Authentication Server Function), UDM (Unified Data
Management), UDR (Unified Data Repository), PCF (Policy Control Function), gNB (5G base station),
UE (User Equipment), VIM (Virtualized Infrastructure Manager), MANO (Management and Orchestration).

## 1. What runs where

| VM         | vCPU / RAM / disk | Scenario     | Contents                                                                                          |
| ---------- | ----------------- | ------------ | ------------------------------------------------------------------------------------------------- |
| `ran-vm`   | 2 / 2 GB / 15 GB  | all          | UERANSIM v3.3.0 (gNB + UEs), tshark, iperf3 client                                                |
| `dn-vm`    | 1 / 1 GB / 5 GB   | all          | iperf3 server (Data Network, N6 side)                                                             |
| `cp-vm`    | 2 / 3 GB / 15 GB  | S1           | Open5GS control plane (NRF, SCP, AMF, SMF, AUSF, UDM, UDR, PCF, NSSF, BSF) + MongoDB 8.0, systemd |
| `upf-vm`   | 1 / 1 GB / 10 GB  | S1           | Open5GS UPF, `ogstun`, N6 NAT                                                                     |
| `cnf-host` | 3 / 4 GB / 30 GB  | S2           | Docker Engine 29.10 + Compose; 11 Open5GS containers + `mongo:8.0`                                |
| `ausf-vm`  | 1 / 1 GB / 10 GB  | S1 (E5 only) | a second AUSF for the scale-out experiment                                                        |

Open5GS **2.8.0~jammy5** (PPA `open5gs/latest`) on both sides: the same packages in the VMs and in
the `open5gs:local` image. All VMs: Ubuntu 22.04 arm64, kernel 5.15, Apple Virtualization.framework.

## 2. Deviations from architecture.md (and why)

| architecture.md                            | Built                                                                                 | Reason                                                                                                                                                                                                                                                                                                                          |
| ------------------------------------------ | ------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Multipass as VM manager                    | **Lima 2.3** (`limactl`, `vmType: vz`)                                                | The Multipass installer needs `sudo` (a password); Lima installs from Homebrew without root and also runs VMs on Apple's hypervisor. One VM per unit, exactly as designed.                                                                                                                                                      |
| Multipass bridge `192.168.64.0/24`         | Lima network **`lima:user-v2`**, `192.168.104.0/24`                                   | On this macOS (26.6) the rootless `vzNAT` bridge marks every VM port as _private_: VMs reach the Mac but not each other (no N2/N3/N6). `user-v2` is Lima's rootless virtual switch with VM-to-VM traffic; SCTP works. It is a userspace switch, so absolute throughput is lower than a kernel bridge – identical for S1 and S2. |
| cloud-init files                           | shell provisioning scripts (`*/provision/*.sh`), same package lists                   | Work with any VM manager (run them inside any Ubuntu 22.04 VM).                                                                                                                                                                                                                                                                 |
| `open5gs-dbctl add` × 1000                 | one bulk upsert in `provision-subscribers.sh`                                         | Same document schema as `open5gs-dbctl add`, seconds instead of minutes.                                                                                                                                                                                                                                                        |
| Compose mounts configs over `/etc/open5gs` | mounted at `/etc/open5gs/custom`                                                      | Mounting over `/etc/open5gs` hid the image's `tls/` directory and the SMF (freeDiameter) failed to start. Now S2 loads exactly the same extra files as S1.                                                                                                                                                                      |
| —                                          | S1: SCP also listens on `CP_IP:7777`                                                  | Needed only so the E5 AUSF in `ausf-vm` can register and reach UDM; applied in every S1 run.                                                                                                                                                                                                                                    |
| `probe-ready.sh` restarts the only gNB/UE  | dedicated probe gNB (RLS `127.0.0.2`, gNB ID 2) and probe UE (IMSI `999700000001000`) | Probing never disturbs the "existing session" UE used in E6/E7.                                                                                                                                                                                                                                                                 |
| OrbStack stopped during measurements       | OrbStack left running                                                                 | It was running a user machine (`ubuntu`); stopping it would kill that. It is the same background load for S1 and S2.                                                                                                                                                                                                            |

## 3. Repository layout (testbed parts)

```
scripts/env.sh, create-vms.sh         # IP helpers (source env.sh); create+provision VMs with Lima
common/provision/{lib,ran-vm,dn-vm}.sh
common/scripts/configure-ueransim.sh  # gNB/UE configs for a given AMF (+ probe gNB/UE)
common/scripts/provision-subscribers.sh
vnf/provision/{cp-vm,upf-vm,ausf-vm}.sh
vnf/scripts/configure-{cp,upf,ausf-vm}.sh
cnf/provision/cnf-host.sh
cnf/docker/{Dockerfile,entrypoint.sh,docker-compose.yml}
cnf/scripts/render-cnf-configs.sh     # writes cnf/configs/docker/ (git-ignored)
measurements/                         # VM-side scripts + experiments.sh / run-all.sh (Mac)
analysis/summarize.py                 # results/ -> results/summary/summary.md (stdlib only)
results/<experiment>/<scenario>/<timestamp>/   # raw data + metadata.json
```

## 4. Build the testbed from nothing (≈ 15 min)

All commands on the Mac, from the repository root, in zsh or bash.

```bash
brew install lima jq                      # no sudo needed
# 1. VMs (each line creates, boots and provisions one VM; they can run in parallel)
for v in ran-vm dn-vm cp-vm upf-vm cnf-host ausf-vm; do bash scripts/create-vms.sh $v & done; wait
source scripts/env.sh && env | grep _IP=  # RAN_IP, DN_IP, CP_IP, UPF_IP, CNF_IP

# 2. Subscriber keys: read at runtime from UERANSIM's defaults, never written to a file
export K=$(vm ran-vm yq '.key' /opt/UERANSIM/config/open5gs-ue.yaml)
export OPC=$(vm ran-vm yq '.op' /opt/UERANSIM/config/open5gs-ue.yaml)

# 3. S1 (VNF)
vm upf-vm sudo UPF_IP=$UPF_IP bash $REPO/vnf/scripts/configure-upf.sh
vm cp-vm  sudo CP_IP=$CP_IP UPF_IP=$UPF_IP bash $REPO/vnf/scripts/configure-cp.sh
vm cp-vm  env K=$K OPC=$OPC bash $REPO/common/scripts/provision-subscribers.sh 1000

# 4. S2 (CNF, Docker)
vm cnf-host bash -c "cd $REPO/cnf/docker && sudo docker build -t open5gs:local ."
vm cnf-host sudo bash $REPO/cnf/scripts/render-cnf-configs.sh docker $CNF_IP
vm cnf-host sudo docker compose -f $REPO/cnf/docker/docker-compose.yml up -d
vm cnf-host sudo docker compose -f $REPO/cnf/docker/docker-compose.yml cp \
   $REPO/common/scripts/provision-subscribers.sh mongodb:/tmp/p.sh
vm cnf-host sudo docker compose -f $REPO/cnf/docker/docker-compose.yml exec -T \
   -e K=$K -e OPC=$OPC mongodb bash /tmp/p.sh 1000
```

`vm <name> <cmd>` is `limactl shell <name> -- <cmd>` (defined in `scripts/env.sh`). The repository
is mounted read-write at the same path in every VM, so `$REPO` works inside VMs too.

## 5. Smoke test (one scenario at a time)

```bash
source scripts/env.sh
bash measurements/experiments.sh S1 activate     # or S2: stops the other scenario's VMs,
                                                 # points the gNB at the AMF, waits for service
vm ran-vm bash $REPO/measurements/probe-ready.sh # seconds until a fresh UE gets a PDU session
UE=$(vm ran-vm bash $REPO/measurements/ue-session.sh up)      # gNB + 1 UE, prints UE IP
vm ran-vm ping -I uesimtun0 -c 4 $DN_IP
vm ran-vm iperf3 -c $DN_IP -B $UE -t 5
vm ran-vm bash $REPO/measurements/ue-session.sh down
```

Interactive UERANSIM (as in architecture.md §10):
`vm ran-vm /opt/UERANSIM/build/nr-gnb -c /opt/UERANSIM/config/testbed-gnb.yaml` and in a second
terminal `vm ran-vm sudo /opt/UERANSIM/build/nr-ue -c /opt/UERANSIM/config/testbed-ue.yaml -n 10`.

## 6. Run the experiments yourself

Single experiment (scenario must be active first):

```bash
bash measurements/experiments.sh S2 activate
bash measurements/experiments.sh S2 E3 3                 # 3 repetitions
NLIST="10 100" bash measurements/experiments.sh S2 E3 1  # choose UE counts
python3 analysis/summarize.py && open results/summary/summary.md
```

| Experiment | RQ      | What it does                                                                                                                | Raw output                       |
| ---------- | ------- | --------------------------------------------------------------------------------------------------------------------------- | -------------------------------- |
| `E1`       | RQ2     | core start (S1: boot both VMs; S2: `compose down/up`), S2 VM boot, AMF restart; time to first served UE                     | `E1-startup/*/startup.csv`       |
| `E2`       | RQ1     | 60 s of `pidstat`/`vmstat`/`free` in the core VMs + `top` on the Mac, in 3 states: idle, 200 UEs, 50 Mbit/s UDP; disk usage | `E2-resources/*/<state>/r*/`     |
| `E3`       | RQ3     | N UEs register + PDU session at once; per-UE latency from the N2 capture                                                    | `E3-cp/*/N*/r*/latency.csv`      |
| `E4`       | RQ4     | RTT (ping), TCP, UDP 50 Mbit/s through the tunnel; UPF CPU per phase; no-tunnel baseline                                    | `E4-up/*/r*/`                    |
| `E5`       | RQ5     | AUSF scale-out 1→2 (S1: start `ausf-vm`; S2: `--scale ausf=2`), then 100 UEs to see if the new instance gets traffic        | `E5-scale/*/scaleout.csv`        |
| `E6`       | RQ6     | `kill -9` of AMF / SMF / UPF; time to new process, to first served UE, outage of an existing session                        | `E6-resilience/*/resilience.csv` |
| `E6host`   | RQ6     | power-off (`limactl stop -f`) + start of a core VM                                                                          | `E6-hostfail/*/hostfail.csv`     |
| `E7`       | RQ2/RQ7 | change an AMF setting and apply it                                                                                          | `E7-config/*/config-change.csv`  |

Whole campaign (both scenarios, ABBA-interleaved, ≈ 3.5 h, keeps the Mac awake):

```bash
nohup bash measurements/run-all.sh 2 > results/campaign.log 2>&1 &
tail -f results/campaign.log
```

Before measuring: Mac on power, other heavy apps closed. Every result directory gets a
`metadata.json` (host, Lima version, VM sizes, Open5GS/UERANSIM/Docker versions).

## 7. Looking at the core yourself

|                           | S1 (VNF)                                                                                                         | S2 (CNF)                                                                                   |
| ------------------------- | ---------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------ |
| NF status                 | `vm cp-vm systemctl status 'open5gs-*'`                                                                          | `vm cnf-host sudo docker compose -f $REPO/cnf/docker/docker-compose.yml ps`                |
| Logs                      | `vm cp-vm sudo tail -f /var/log/open5gs/amf.log`                                                                 | `... docker compose ... logs -f amf`                                                       |
| Metrics (Prometheus text) | `vm cp-vm curl -s $CP_IP:9090/metrics` (AMF), `:9091` SMF, `:9092` PCF; `vm upf-vm curl -s $UPF_IP:9093/metrics` | `vm cnf-host sudo docker compose ... exec amf curl -s localhost:9090/metrics`              |
| Live resources            | `vm cp-vm pidstat -u -r -C open5gs 1`                                                                            | `vm cnf-host sudo docker stats` or the same `pidstat`                                      |
| NRF registry              | `vm cp-vm curl -s --http2-prior-knowledge http://127.0.0.10:7777/nnrf-nfm/v1/nf-instances`                       | `... exec -T nrf curl -s --http2-prior-knowledge http://nrf:7777/nnrf-nfm/v1/nf-instances` |
| Host cost per VM          | `limactl list`; Activity Monitor: `com.apple.Virtualization.VirtualMachine` processes (one per VM)               | same                                                                                       |

## 8. Stop, restart, delete

```bash
limactl stop cp-vm upf-vm            # S1 off   |  limactl stop cnf-host   # S2 off
limactl start cp-vm                  # IPs are stable (DHCP lease per MAC)
limactl list
limactl delete -f ran-vm dn-vm cp-vm upf-vm cnf-host ausf-vm   # remove everything
```

## 9. Troubleshooting seen while building

| Symptom                                                                        | Cause / fix                                                                                                                                                                                                                            |
| ------------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| gNB stuck at "Trying to establish SCTP connection", ARP unanswered between VMs | `vzNAT` isolates VMs on macOS 26. Use `lima:user-v2` (`limactl edit <vm> --set '.networks = [{"lima":"user-v2"}]'`).                                                                                                                   |
| SCP fails "Address already in use" on cp-vm                                    | Two NFs on the same `IP:7777`; only the SCP gets the extra external listener.                                                                                                                                                          |
| S2 SMF restarts with freeDiameter "Invalid argument"                           | `/etc/open5gs/tls` hidden by a volume; mount configs at `/etc/open5gs/custom`.                                                                                                                                                         |
| S2 core needs ~14 s after `compose up`                                         | NFs start before the NRF listens; their first NRF registration fails and Open5GS retries after ~10 s. `depends_on` waits for container start, not readiness. A healthcheck + `condition: service_healthy` on `nrf` would shorten this. |
| `git describe` in ran-vm: "dubious ownership"                                  | Use `sudo git -C /opt/UERANSIM describe --tags`.                                                                                                                                                                                       |
