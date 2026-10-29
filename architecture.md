# Testbed Architecture and Setup Guide

**Project:** Network Function Virtualization and Cloud-Native 5G Core Architectures
**Goal:** compare Virtualized Network Functions (VNFs) with Containerized / Cloud-native Network Functions (CNFs) for the 5G Core (5GC).
**Stack:** Open5GS (5GC) + UERANSIM (gNB and UE simulator), on an Apple Silicon (arm64) MacBook.

> Status: design + step-by-step instructions. All scripts below are meant to be copied into the
> repository layout from [section 8](#8-repository-layout). Versions were current in October 2026;
> always record the versions you actually installed (see [section 12](#12-results-format-and-metadata)).

---

## Table of contents

1. [Research questions](#1-research-questions)
2. [Design principles (fairness rules)](#2-design-principles-fairness-rules)
3. [Components and versions](#3-components-and-versions)
4. [Physical architecture (host and VMs)](#4-physical-architecture-host-and-vms)
5. [Logical 5G Core architecture](#5-logical-5g-core-architecture)
6. [Test scenarios](#6-test-scenarios)
7. [Network and addressing plan](#7-network-and-addressing-plan)
8. [Repository layout](#8-repository-layout)
9. [Setup: step by step](#9-setup-step-by-step)
10. [Smoke test (end-to-end check)](#10-smoke-test-end-to-end-check)
11. [Experiments and measurement methodology](#11-experiments-and-measurement-methodology)
12. [Results format and metadata](#12-results-format-and-metadata)
13. [Threats to validity](#13-threats-to-validity)
14. [Troubleshooting](#14-troubleshooting)
15. [Optional extensions](#15-optional-extensions)
16. [References](#16-references)

---

## 1. Research questions

Mapped to the comparison criteria in [docs/README.md](docs/README.md):

| # | Question | Area |
|---|----------|------|
| RQ1 | How much CPU, memory and disk does the same 5GC need as VNFs vs CNFs, idle and under load? | Resources |
| RQ2 | How long does it take to deploy, start and restart the core in each model? | Lifecycle |
| RQ3 | Does the deployment model change control-plane latency (UE registration, PDU session setup) as the number of UEs grows? | Performance |
| RQ4 | Does it change user-plane throughput, latency and UPF CPU cost? | Performance |
| RQ5 | How fast does each model scale out and how does it behave under scaling? | Scalability |
| RQ6 | How fast does each model recover from Network Function (NF) or host failure? | Resilience |
| RQ7 | How complex is configuration, upgrade and observability in each model? | Operations |

---

## 2. Design principles (fairness rules)

The only variable between scenarios must be **the virtualization / packaging layer**. Everything else is held constant:

1. **Same 5GC software and version.** Open5GS from the same PPA (Personal Package Archive) in VMs and in container images, installed at the same time. Record exact package versions.
2. **Same hardware and hypervisor.** All scenarios run on the same Mac, inside Multipass VMs (Apple Hypervisor). Only one scenario runs at a time.
3. **Same resource budget.** The VMs that host the core in the VNF scenario get in total the same vCPU and RAM as the single VM that hosts the containers (3 vCPU, 4 GB).
4. **Same traffic generator and vantage point.** UERANSIM always runs in the same `ran-vm`, and the iperf3 server always runs in the same `dn-vm`. Captures are taken on `ran-vm`, so timestamps come from the same clock in every scenario.
5. **Same 5GC parameters.** PLMN (Public Land Mobile Network) 999/70, TAC (Tracking Area Code) 1, S-NSSAI (slice) SST 1, DNN (Data Network Name) `internet`, UE pool `10.45.0.0/16`.
6. **Repetition.** Every measurement is repeated at least 10 times. Scenario order is interleaved / randomized to avoid thermal and time-of-day bias.
7. **Automation.** Every step is a script, so runs are reproducible and comparable.

---

## 3. Components and versions

| Component | Role | Version policy |
|-----------|------|----------------|
| macOS on Apple Silicon (arm64) | Physical host | record macOS version and chip (M1/M2/M3/M4) |
| [Multipass](https://canonical.com/multipass) | VM manager (acts as a minimal VIM, Virtualized Infrastructure Manager) | latest stable |
| Ubuntu 22.04 LTS (arm64) | Guest OS for every VM | same image for all VMs |
| [Open5GS](https://open5gs.org) | 5GC: NRF, SCP, AMF, SMF, UPF, AUSF, UDM, UDR, PCF, NSSF, BSF | `ppa:open5gs/latest` (2.7.x at time of writing) |
| MongoDB 8.0 | Subscriber database for UDR / PCF | `mongodb-org` 8.0 in VMs, `mongo:8.0` image in containers |
| [UERANSIM](https://github.com/aligungr/UERANSIM) | Simulated gNB (`nr-gnb`) and UEs (`nr-ue`) | latest release tag, built from source |
| Docker Engine + Compose v2 | Container runtime for scenario S2 | latest stable |
| [k3s](https://k3s.io) | Lightweight Kubernetes for scenario S3 | latest stable |
| yq (mikefarah, v4) | Scripted YAML editing of Open5GS configs | latest binary |
| tshark, iperf3, sysstat (pidstat), jq, python3 + pandas | Measurement tools | Ubuntu 22.04 packages |

Acronyms used for 5GC NFs: AMF (Access and Mobility Management Function), SMF (Session Management Function), UPF (User Plane Function), NRF (NF Repository Function), SCP (Service Communication Proxy), AUSF (Authentication Server Function), UDM (Unified Data Management), UDR (Unified Data Repository), PCF (Policy Control Function), NSSF (Network Slice Selection Function), BSF (Binding Support Function).

> OrbStack is installed on this Mac. It is handy for quick development, but **do not use it for
> measurements**: it runs its own Linux VM in the background, which adds noise. Stop it with
> `orb stop` before every measurement session.

---

## 4. Physical architecture (host and VMs)

```
┌──────────────────────────────── MacBook (Apple Silicon, macOS) ────────────────────────────────┐
│  Apple Hypervisor.framework  ←  Multipass                                                       │
│                                                                                                 │
│  Always on (all scenarios)          Scenario-specific (only one group runs at a time)          │
│  ┌──────────────┐ ┌────────────┐    ┌───────────┐ ┌───────────┐   ┌─────────────────────────┐  │
│  │ ran-vm       │ │ dn-vm      │    │ cp-vm     │ │ upf-vm    │   │ cnf-host                │  │
│  │ UERANSIM     │ │ iperf3 -s  │    │ S1: VNF   │ │ S1: VNF   │   │ S2: Docker Compose      │  │
│  │ gNB + UEs    │ │ (Data Net) │    │ control   │ │ user      │   │ S3: k3s (Kubernetes)    │  │
│  │ tshark       │ │            │    │ plane+DB  │ │ plane     │   │                         │  │
│  │ 2 vCPU, 2 GB │ │ 1 vCPU,1 GB│    │ 2 vCPU,3GB│ │ 1 vCPU,1GB│   │ 3 vCPU, 4 GB            │  │
│  └──────┬───────┘ └─────┬──────┘    └─────┬─────┘ └─────┬─────┘   └────────────┬────────────┘  │
│         └───────────────┴──── Multipass bridge network (e.g. 192.168.64.0/24) ─┴───────────────│
└─────────────────────────────────────────────────────────────────────────────────────────────────┘
                                         (optional) aio-vm, 3 vCPU / 4 GB, for scenario S0
```

### VM sizing

| VM | vCPU | RAM | Disk | Used in | Contents |
|----|------|-----|------|---------|----------|
| `ran-vm` | 2 | 2 GB | 15 GB | all | UERANSIM, tshark, measurement scripts |
| `dn-vm` | 1 | 1 GB | 5 GB | all (user-plane tests) | iperf3 server (stands in for the Data Network, N6 side) |
| `cp-vm` | 2 | 3 GB | 15 GB | S1 | Open5GS control-plane NFs + MongoDB |
| `upf-vm` | 1 | 1 GB | 10 GB | S1 | Open5GS UPF |
| `cnf-host` | 3 | 4 GB | 30 GB | S2, S3 | Docker Engine and k3s (never both running) |
| `aio-vm` (optional) | 3 | 4 GB | 15 GB | S0 | All NFs natively in one VM |

Peak usage on the Mac is about 7 GB RAM and 6 vCPU (always-on VMs + one scenario). Stop the VMs of the scenario you are not measuring:
`multipass stop cp-vm upf-vm` or `multipass stop cnf-host`.

### Mapping to the ETSI NFV reference architecture

| ETSI NFV block | This testbed (VNF side) | Cloud-native equivalent (CNF side) |
|----------------|-------------------------|------------------------------------|
| NFVI (infrastructure) | Mac + Apple Hypervisor + Multipass VMs | `cnf-host` VM + container runtime |
| VIM | Multipass (launch/stop/delete VMs) | Kubernetes (k3s) / Docker Engine |
| VNFM (VNF Manager) | cloud-init + shell scripts (manual lifecycle) | Kubernetes controllers (Deployment, ReplicaSet), Compose |
| NFVO (orchestrator) | not implemented (see [section 15](#15-optional-extensions)) | Kubernetes control plane + manifests |
| VNF / CNF | Open5GS NFs as systemd services in VMs | Open5GS NFs as containers / pods |

Be explicit about this in the report: the VNF side uses a simplified, script-based "MANO" (Management and Orchestration), not a full OSM/OpenStack stack.

---

## 5. Logical 5G Core architecture

Identical in every scenario; only where each box runs changes.

```mermaid
flowchart LR
  subgraph RAN["ran-vm (UERANSIM)"]
    UE["UE(s)<br/>nr-ue"] --- GNB["gNB<br/>nr-gnb"]
  end
  subgraph CP["5GC control plane"]
    AMF; SMF; NRF; SCP; AUSF; UDM; UDR; PCF; NSSF; BSF
    DB[(MongoDB)]
  end
  subgraph UP["5GC user plane"]
    UPF
  end
  DN["dn-vm<br/>iperf3 server"]

  GNB -- "N2: NGAP over SCTP :38412" --> AMF
  GNB -- "N3: GTP-U over UDP :2152" --> UPF
  SMF -- "N4: PFCP over UDP :8805" --> UPF
  UPF -- "N6: IP + NAT" --> DN
  AMF -- "SBI HTTP/2 :7777" --> SCP
  SMF -- "SBI" --> SCP
  AUSF -- "SBI" --> SCP
  UDM -- "SBI" --> SCP
  PCF -- "SBI" --> SCP
  NSSF -- "SBI" --> SCP
  BSF -- "SBI" --> SCP
  UDR -- "SBI" --> SCP
  SCP -- "discovery / registration" --> NRF
  UDR --> DB
  PCF --> DB
```

### Interfaces

| Interface | Between | Protocol / port | Notes |
|-----------|---------|-----------------|-------|
| N1 | UE ↔ AMF | NAS (Non-Access Stratum), carried inside NGAP | 5GMM (mobility) and 5GSM (session) messages |
| N2 | gNB ↔ AMF | NGAP over SCTP, port 38412 | SCTP must work across VMs / containers |
| N3 | gNB ↔ UPF | GTP-U over UDP, port 2152 | user-plane tunnel |
| N4 | SMF ↔ UPF | PFCP over UDP, port 8805 | session rules pushed to the UPF |
| N6 | UPF ↔ Data Network | plain IP | UE pool `10.45.0.0/16`, NAT on the UPF host |
| SBI | all control-plane NFs | HTTP/2 (REST), port 7777 | NFs go through the SCP, which uses the NRF |
| RLS | UE ↔ gNB (UERANSIM only) | UDP 4997 on loopback | simulated radio link, not 3GPP |

### Fixed 5GC parameters

| Parameter | Value |
|-----------|-------|
| MCC / MNC | 999 / 70 (test PLMN, Open5GS and UERANSIM default) |
| TAC | 1 |
| Slice | SST 1, no SD |
| DNN | `internet` |
| UE IP pool | `10.45.0.0/16`, gateway `10.45.0.1` on `ogstun` |
| IMSIs | `999700000000001` upward (one per simulated UE) |
| NAS ciphering | NEA0 (null) preferred, so NAS is readable in captures (lab only) |
| Subscriber K / OPc | UERANSIM's default test values, read at runtime from `config/open5gs-ue.yaml`. **Never commit keys** (see AGENTS.md). |

---

## 6. Test scenarios

| ID | Name | Packaging | Granularity | Orchestration | Host |
|----|------|-----------|-------------|---------------|------|
| **S0** (optional) | Native baseline | processes (systemd) | all NFs in one VM | none | `aio-vm` |
| **S1** | VNF | VMs | 2 VMs: control plane (+DB), user plane | Multipass + cloud-init + scripts | `cp-vm`, `upf-vm` |
| **S2** | CNF, Docker | containers | 1 container per NF (+DB) | Docker Compose | `cnf-host` |
| **S3** | CNF, Kubernetes | pods | 1 pod per NF (+DB) | k3s | `cnf-host` |
| S1b (optional) | Fine-grained VNF | VMs | 1 VM per NF | Multipass | many small VMs |

Why these:

- **S1 vs S2** isolates "VM vs container" packaging.
- **S2 vs S3** isolates the cost and benefit of an orchestrator (Kubernetes) on top of containers.
- **S0** shows the overhead of splitting the core at all.
- **S1b** makes granularity equal to the CNF side (one NF per unit). It is mostly useful for the density and resource experiments, because it is RAM-hungry.

### S1: VNF

```
ran-vm ──N2/SCTP──▶ cp-vm  [ nrf scp amf smf ausf udm udr pcf nssf bsf + mongod ]  (systemd)
   │                   │ N4/PFCP
   └──────N3/GTP-U───▶ upf-vm [ upf + ogstun + NAT ] ──N6──▶ dn-vm
```

Inside `cp-vm` the NFs talk over loopback (127.0.0.x, Open5GS defaults). Only N2 and N4 are bound to the VM's external IP.

### S2: CNF on Docker

```
                    cnf-host (Docker Engine, one bridge network "core")
ran-vm ──N2──▶ :38412/sctp ─DNAT─▶ [amf]   [smf]──N4──▶[upf]──NAT──▶ dn-vm
   └─────N3──▶ :2152/udp  ─DNAT───────────────────────▲
                         [nrf] [scp] [ausf] [udm] [udr] [pcf] [nssf] [bsf] [mongodb]
```

NFs find each other by Compose service name (`nrf`, `scp`, ...). AMF and UPF are reached from outside through published ports. Docker's NAT is part of what is measured here.

### S3: CNF on Kubernetes (k3s)

```
                    cnf-host (k3s, namespace open5gs)
ran-vm ──N2──▶ node IP:38412 ── amf  (hostNetwork pod)
   └─────N3──▶ node IP:2152  ── upf  (hostNetwork pod, privileged, ogstun + NAT on node)
               pods + Services: nrf scp smf ausf udm udr pcf nssf bsf mongodb (PVC)
```

AMF and UPF use `hostNetwork: true`. This is the simplest way to expose SCTP (N2) and GTP-U (N3) to a node outside the cluster. Production setups use Multus with separate N2/N3 networks instead (see [section 15](#15-optional-extensions)).

---

## 7. Network and addressing plan

Multipass assigns VM IPs by DHCP on its bridge (on macOS usually `192.168.64.0/24`). Scripts never hard-code them; they read them into variables:

| Variable | Meaning | How to get it (on the Mac) |
|----------|---------|----------------------------|
| `RAN_IP` | `ran-vm` address (gNB N2/N3) | `ip_of ran-vm` |
| `DN_IP` | `dn-vm` address (iperf3 server) | `ip_of dn-vm` |
| `CP_IP` | `cp-vm` address (AMF N2, SMF N4) | `ip_of cp-vm` |
| `UPF_IP` | `upf-vm` address (UPF N3, N4) | `ip_of upf-vm` |
| `CNF_IP` | `cnf-host` address (AMF N2, UPF N3 in S2/S3) | `ip_of cnf-host` |
| `AMF_IP` | where the gNB connects: `CP_IP` in S1, `CNF_IP` in S2/S3, `AIO_IP` in S0 | set per scenario |

Helper (put it in `scripts/env.sh` and `source` it):

```bash
# scripts/env.sh
ip_of() { multipass info "$1" --format json | jq -r ".info[\"$1\"].ipv4[0]"; }
export REPO=~/Documents/Repositories/advanced5G
export RAN_IP=$(ip_of ran-vm) DN_IP=$(ip_of dn-vm)
export CP_IP=$(ip_of cp-vm 2>/dev/null) UPF_IP=$(ip_of upf-vm 2>/dev/null)
export CNF_IP=$(ip_of cnf-host 2>/dev/null)
```

Other address ranges:

| Range | Use |
|-------|-----|
| `10.45.0.0/16` | UE IP pool (`ogstun` on the UPF host) |
| `127.0.0.x` | Open5GS default loopback addresses inside `cp-vm` / `aio-vm` (NRF .10, SCP .200, AMF .5, SMF .4, UPF .7, AUSF .11, UDM .12, PCF .13, NSSF .14, BSF .15, UDR .20) |
| Docker bridge `core` | auto-assigned, NFs use names, not IPs |
| `10.42.0.0/16`, `10.43.0.0/16` | k3s pod and Service CIDRs (defaults) |

Metrics endpoints (Prometheus format), same ports in every scenario: AMF `:9090`, SMF `:9091`, PCF `:9092`, UPF `:9093`.

---

## 8. Repository layout

Target layout once the scripts from this guide are added (update `README.md` and `AGENTS.md` when you create them):

```
advanced5G/
├── architecture.md                  # this file
├── docs/                            # project documentation
├── scripts/
│   └── env.sh                       # IP helper (section 7)
├── common/
│   ├── cloud-init/ran-vm.yaml       # UERANSIM + measurement tools
│   ├── cloud-init/dn-vm.yaml        # iperf3 server
│   └── scripts/
│       ├── provision-subscribers.sh # add N subscribers to MongoDB
│       └── configure-ueransim.sh    # render gNB/UE configs for a given AMF_IP
├── vnf/
│   ├── cloud-init/cp-vm.yaml
│   ├── cloud-init/upf-vm.yaml
│   ├── cloud-init/aio-vm.yaml       # optional S0
│   └── scripts/configure-cp.sh, configure-upf.sh
├── cnf/
│   ├── cloud-init/cnf-host.yaml
│   ├── docker/Dockerfile, entrypoint.sh, docker-compose.yml
│   ├── scripts/render-cnf-configs.sh, render-k8s.sh
│   ├── configs/{docker,k8s}/        # generated Open5GS configs
│   └── k8s/mongo-pvc.yaml, amf-upf-mongo.yaml, open5gs.yaml (generated)
├── measurements/
│   ├── probe-ready.sh               # waits until the core serves a UE
│   ├── measure-startup.sh           # E1
│   ├── collect-resources.sh         # E2
│   ├── run-cp-load.sh, parse-ngap.py  # E3
│   ├── run-up.sh                    # E4
│   └── collect-metadata.sh
└── results/<experiment>/<scenario>/<timestamp>/   # raw data, never hand-edited
```

Suggested `.gitignore` additions: `tools/`, `*.pcapng` (or use Git LFS for captures you want to keep), `cnf/configs/*/` if you prefer regenerating them.

---

## 9. Setup: step by step

All commands are run **on the Mac** unless the heading says otherwise. The repo is mounted into every VM at `/home/ubuntu/advanced5G` so scripts and results live in one place.

### 9.1 Mac preparation

```bash
brew install --cask multipass
brew install jq
multipass version
orb stop                       # OrbStack off during measurements
```

If `multipass mount` of `~/Documents/...` fails, give **multipassd** Full Disk Access in *System Settings → Privacy & Security*.

### 9.2 Shared VMs: `ran-vm` and `dn-vm`

`common/cloud-init/ran-vm.yaml`:

```yaml
#cloud-config
package_update: true
packages: [make, gcc, g++, cmake, git, libsctp-dev, lksctp-tools, iproute2,
           iperf3, sysstat, jq, python3-pandas, curl]
runcmd:
  # yq binary (the snap version cannot write outside $HOME)
  - curl -fsSL -o /usr/local/bin/yq https://github.com/mikefarah/yq/releases/latest/download/yq_linux_$(dpkg --print-architecture) && chmod +x /usr/local/bin/yq
  # tshark without interactive prompt, allow capture for user ubuntu
  - echo "wireshark-common wireshark-common/install-setuid boolean true" | debconf-set-selections
  - DEBIAN_FRONTEND=noninteractive apt-get install -y tshark
  - usermod -aG wireshark ubuntu
  # UERANSIM, latest release tag
  - git clone https://github.com/aligungr/UERANSIM /opt/UERANSIM
  - cd /opt/UERANSIM && git checkout $(git describe --tags --abbrev=0) && make -j$(nproc)
  - chown -R ubuntu:ubuntu /opt/UERANSIM
```

`common/cloud-init/dn-vm.yaml`:

```yaml
#cloud-config
package_update: true
packages: [iperf3]
write_files:
  - path: /etc/systemd/system/iperf3-server.service
    content: |
      [Unit]
      Description=iperf3 server (Data Network endpoint)
      After=network-online.target
      [Service]
      ExecStart=/usr/bin/iperf3 -s
      Restart=always
      [Install]
      WantedBy=multi-user.target
runcmd:
  - systemctl daemon-reload
  - systemctl enable --now iperf3-server
```

Launch (the UERANSIM build takes a while, hence the long timeout):

```bash
cd ~/Documents/Repositories/advanced5G
multipass launch 22.04 --name ran-vm --cpus 2 --memory 2G --disk 15G \
  --cloud-init common/cloud-init/ran-vm.yaml --timeout 1800
multipass launch 22.04 --name dn-vm --cpus 1 --memory 1G --disk 5G \
  --cloud-init common/cloud-init/dn-vm.yaml
multipass mount "$PWD" ran-vm:/home/ubuntu/advanced5G
multipass exec ran-vm -- ls /opt/UERANSIM/build    # expect nr-gnb nr-ue nr-cli nr-binder
```

`common/scripts/configure-ueransim.sh` (runs **on ran-vm**; renders gNB/UE configs for a given AMF):

```bash
#!/usr/bin/env bash
# usage: configure-ueransim.sh <AMF_IP>
set -euo pipefail
export AMF_IP=${1:?AMF_IP}
export RAN_IP=$(hostname -I | awk '{print $1}')
C=/opt/UERANSIM/config
cp $C/open5gs-gnb.yaml $C/testbed-gnb.yaml
yq -i '.ngapIp = strenv(RAN_IP) | .gtpIp = strenv(RAN_IP) |
       .amfConfigs = [{"address": strenv(AMF_IP), "port": 38412}]' $C/testbed-gnb.yaml
cp $C/open5gs-ue.yaml $C/testbed-ue.yaml       # defaults: IMSI 999700000000001, 127.0.0.1 gNB
echo "gNB -> AMF $AMF_IP (N2/N3 from $RAN_IP)"
```

`linkIp` and the UE's `gnbSearchList` stay at `127.0.0.1` because the UE and gNB share `ran-vm`.

`common/scripts/provision-subscribers.sh` (runs wherever `mongosh` can reach the Open5GS database):

```bash
#!/usr/bin/env bash
# usage: K=<hex> OPC=<hex> provision-subscribers.sh <count>
# Adds IMSIs 999700000000001 .. 99970000000000N with DNN internet, SST 1.
set -euo pipefail
N=${1:-10}
: "${K:?set K}" "${OPC:?set OPC}"
DBCTL=${DBCTL:-/tmp/open5gs-dbctl}
[ -x "$DBCTL" ] || { curl -fsSL -o "$DBCTL" \
  https://raw.githubusercontent.com/open5gs/open5gs/main/misc/db/open5gs-dbctl; chmod +x "$DBCTL"; }
for i in $(seq 1 "$N"); do
  "$DBCTL" add "$(printf '99970%010d' "$i")" "$K" "$OPC" >/dev/null
done
echo "provisioned $N subscribers"
```

Read K and OPc from UERANSIM's config instead of writing them anywhere:

```bash
export K=$(multipass exec ran-vm -- yq '.key' /opt/UERANSIM/config/open5gs-ue.yaml)
export OPC=$(multipass exec ran-vm -- yq '.op' /opt/UERANSIM/config/open5gs-ue.yaml)
```

Provision **1000 subscribers** in every scenario, even if a test uses fewer, so database size is identical.

### 9.3 Scenario S1: VNF (`cp-vm` + `upf-vm`)

`vnf/cloud-init/cp-vm.yaml`:

```yaml
#cloud-config
package_update: true
packages: [gnupg, curl, software-properties-common, jq, sysstat, tcpdump]
runcmd:
  - curl -fsSL -o /usr/local/bin/yq https://github.com/mikefarah/yq/releases/latest/download/yq_linux_$(dpkg --print-architecture) && chmod +x /usr/local/bin/yq
  # MongoDB 8.0
  - curl -fsSL https://www.mongodb.org/static/pgp/server-8.0.asc | gpg -o /usr/share/keyrings/mongodb-server-8.0.gpg --dearmor
  - echo "deb [ arch=amd64,arm64 signed-by=/usr/share/keyrings/mongodb-server-8.0.gpg ] https://repo.mongodb.org/apt/ubuntu jammy/mongodb-org/8.0 multiverse" > /etc/apt/sources.list.d/mongodb-org-8.0.list
  # Open5GS: control-plane NFs only (no 4G EPC functions, no UPF)
  - add-apt-repository -y ppa:open5gs/latest
  - apt-get update
  - DEBIAN_FRONTEND=noninteractive apt-get install -y mongodb-org
      open5gs-nrf open5gs-scp open5gs-amf open5gs-smf open5gs-ausf
      open5gs-udm open5gs-udr open5gs-pcf open5gs-nssf open5gs-bsf
  - systemctl enable --now mongod
```

`vnf/cloud-init/upf-vm.yaml`:

```yaml
#cloud-config
package_update: true
packages: [software-properties-common, curl, sysstat, tcpdump, iptables]
write_files:
  - path: /etc/sysctl.d/99-upf.conf
    content: "net.ipv4.ip_forward=1\n"
bootcmd:
  # N6 NAT for the UE pool, re-applied on every boot
  - iptables -t nat -C POSTROUTING -s 10.45.0.0/16 ! -o ogstun -j MASQUERADE 2>/dev/null || iptables -t nat -A POSTROUTING -s 10.45.0.0/16 ! -o ogstun -j MASQUERADE
runcmd:
  - curl -fsSL -o /usr/local/bin/yq https://github.com/mikefarah/yq/releases/latest/download/yq_linux_$(dpkg --print-architecture) && chmod +x /usr/local/bin/yq
  - add-apt-repository -y ppa:open5gs/latest
  - apt-get update
  - DEBIAN_FRONTEND=noninteractive apt-get install -y open5gs-upf
  - sysctl --system
```

If a package name is not found, list them with `apt-cache search open5gs` (Open5GS ships one package per NF plus the `open5gs` metapackage).

`vnf/scripts/configure-cp.sh` (runs **on cp-vm** as root):

```bash
#!/usr/bin/env bash
set -euo pipefail
: "${CP_IP:?}" "${UPF_IP:?}"
C=/etc/open5gs
# N2: AMF listens on the VM's external address
yq -i '.amf.ngap.server = [{"address": strenv(CP_IP)}]' $C/amf.yaml
# N4: SMF PFCP server on the external address, remote UPF as PFCP peer
yq -i '.smf.pfcp.server = [{"address": strenv(CP_IP)}]' $C/smf.yaml
yq -i '.smf.pfcp.client.upf = [{"address": strenv(UPF_IP)}]' $C/smf.yaml
# Metrics reachable from outside, fixed ports shared by all scenarios
yq -i '.amf.metrics.server = [{"address": strenv(CP_IP), "port": 9090}]' $C/amf.yaml
yq -i '.smf.metrics.server = [{"address": strenv(CP_IP), "port": 9091}]' $C/smf.yaml
yq -i '.pcf.metrics.server = [{"address": strenv(CP_IP), "port": 9092}]' $C/pcf.yaml
# Null ciphering first, so NAS can be decoded in captures (lab only)
yq -i '.amf.security.ciphering_order = ["NEA0", "NEA1", "NEA2"]' $C/amf.yaml
systemctl restart open5gs-nrfd open5gs-scpd
sleep 2
systemctl restart open5gs-amfd open5gs-smfd open5gs-ausfd open5gs-udmd \
  open5gs-udrd open5gs-pcfd open5gs-nssfd open5gs-bsfd
```

`vnf/scripts/configure-upf.sh` (runs **on upf-vm** as root):

```bash
#!/usr/bin/env bash
set -euo pipefail
: "${UPF_IP:?}"
C=/etc/open5gs
yq -i '.upf.pfcp.server = [{"address": strenv(UPF_IP)}]' $C/upf.yaml
yq -i '.upf.gtpu.server = [{"address": strenv(UPF_IP)}]' $C/upf.yaml
yq -i '.upf.metrics.server = [{"address": strenv(UPF_IP), "port": 9093}]' $C/upf.yaml
systemctl restart open5gs-upfd
ip -br addr show ogstun      # expect 10.45.0.1/16, state UP/UNKNOWN
```

Launch and configure:

```bash
cd ~/Documents/Repositories/advanced5G
multipass launch 22.04 --name cp-vm  --cpus 2 --memory 3G --disk 15G --cloud-init vnf/cloud-init/cp-vm.yaml  --timeout 1200
multipass launch 22.04 --name upf-vm --cpus 1 --memory 1G --disk 10G --cloud-init vnf/cloud-init/upf-vm.yaml --timeout 1200
for vm in cp-vm upf-vm; do multipass mount "$PWD" $vm:/home/ubuntu/advanced5G; done
source scripts/env.sh

multipass exec upf-vm -- sudo UPF_IP=$UPF_IP bash advanced5G/vnf/scripts/configure-upf.sh
multipass exec cp-vm  -- sudo CP_IP=$CP_IP UPF_IP=$UPF_IP bash advanced5G/vnf/scripts/configure-cp.sh

# subscribers (cp-vm has mongosh from mongodb-org)
multipass exec cp-vm -- sudo K=$K OPC=$OPC bash advanced5G/common/scripts/provision-subscribers.sh 1000

# checks
multipass exec cp-vm -- sudo grep -i "pfcp associated" /var/log/open5gs/smf.log | tail -1
multipass exec cp-vm -- sudo ss -lnp --sctp | grep 38412
multipass exec ran-vm -- bash advanced5G/common/scripts/configure-ueransim.sh $CP_IP
```

Then run the [smoke test](#10-smoke-test-end-to-end-check).

### 9.4 Scenario S2: CNF on Docker (`cnf-host`)

`cnf/cloud-init/cnf-host.yaml`:

```yaml
#cloud-config
package_update: true
packages: [curl, jq, sysstat, tcpdump, iptables]
runcmd:
  - curl -fsSL -o /usr/local/bin/yq https://github.com/mikefarah/yq/releases/latest/download/yq_linux_$(dpkg --print-architecture) && chmod +x /usr/local/bin/yq
  - curl -fsSL https://get.docker.com | sh
  - usermod -aG docker ubuntu
  - modprobe sctp && echo sctp > /etc/modules-load.d/sctp.conf
```

`cnf/docker/Dockerfile` (one image with all NFs; build per-NF images with `--build-arg` for the disk-footprint experiment):

```dockerfile
FROM ubuntu:22.04
ARG DEBIAN_FRONTEND=noninteractive
ARG PACKAGES="open5gs-nrf open5gs-scp open5gs-amf open5gs-smf open5gs-upf open5gs-ausf \
              open5gs-udm open5gs-udr open5gs-pcf open5gs-nssf open5gs-bsf"
# Stop package scripts from trying to start services during the build
RUN printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d && chmod +x /usr/sbin/policy-rc.d
RUN apt-get update \
 && apt-get install -y --no-install-recommends software-properties-common gnupg ca-certificates \
      iproute2 iptables iputils-ping curl \
 && add-apt-repository -y ppa:open5gs/latest \
 && apt-get update \
 && apt-get install -y --no-install-recommends $PACKAGES \
 && rm -rf /var/lib/apt/lists/*
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
```

`cnf/docker/entrypoint.sh`:

```bash
#!/bin/sh
# For the UPF: create the TUN device for the UE pool and NAT towards N6.
set -e
case "$1" in
  open5gs-upfd)
    ip tuntap add name ogstun mode tun 2>/dev/null || true
    ip addr add 10.45.0.1/16 dev ogstun 2>/dev/null || true
    ip link set ogstun up
    iptables -t nat -C POSTROUTING -s 10.45.0.0/16 ! -o ogstun -j MASQUERADE 2>/dev/null \
      || iptables -t nat -A POSTROUTING -s 10.45.0.0/16 ! -o ogstun -j MASQUERADE
    ;;
esac
exec "$@"
```

`cnf/scripts/render-cnf-configs.sh` (runs **on cnf-host**; starts from the image's own default configs, so the CNF configs come from exactly the same Open5GS version):

```bash
#!/usr/bin/env bash
# usage: render-cnf-configs.sh docker|k8s <HOST_IP>
set -euo pipefail
MODE=${1:?docker|k8s}; export HOST_IP=${2:?host IP}
OUT=$(cd "$(dirname "$0")/.." && pwd)/configs/$MODE
IMG=open5gs:local
SBI_NFS="nrf scp amf smf ausf udm udr pcf nssf bsf"
mkdir -p "$OUT"

for nf in $SBI_NFS upf; do
  docker run --rm --entrypoint cat $IMG /etc/open5gs/$nf.yaml > "$OUT/$nf.yaml"
  yq -i 'del(.logger.file)' "$OUT/$nf.yaml"            # log to stdout/stderr
done

for nf in $SBI_NFS; do
  f=$OUT/$nf.yaml
  # SBI server on eth0, advertised to the NRF under the Service / Compose name
  yq -i ".$nf.sbi.server = [{\"dev\": \"eth0\", \"advertise\": \"$nf\", \"port\": 7777}]" "$f"
  if [ "$nf" = scp ]; then
    yq -i '.scp.sbi.client.nrf = [{"uri": "http://nrf:7777"}]' "$f"
  elif [ "$nf" != nrf ]; then
    yq -i ".$nf.sbi.client.scp = [{\"uri\": \"http://scp:7777\"}]" "$f"
  fi
  if yq -e 'has("db_uri")' "$f" >/dev/null 2>&1; then
    yq -i '.db_uri = "mongodb://mongodb/open5gs"' "$f"
  fi
done

yq -i '.amf.metrics.server = [{"address": "0.0.0.0", "port": 9090}]' "$OUT/amf.yaml"
yq -i '.smf.metrics.server = [{"address": "0.0.0.0", "port": 9091}]' "$OUT/smf.yaml"
yq -i '.pcf.metrics.server = [{"address": "0.0.0.0", "port": 9092}]' "$OUT/pcf.yaml"
yq -i '.upf.metrics.server = [{"address": "0.0.0.0", "port": 9093}]' "$OUT/upf.yaml"
yq -i '.amf.security.ciphering_order = ["NEA0", "NEA1", "NEA2"]'      "$OUT/amf.yaml"
yq -i '.smf.pfcp.server = [{"dev": "eth0"}]'                           "$OUT/smf.yaml"

if [ "$MODE" = docker ]; then
  yq -i '.amf.ngap.server = [{"dev": "eth0"}]'                         "$OUT/amf.yaml"
  yq -i '.smf.pfcp.client.upf = [{"address": "upf"}]'                  "$OUT/smf.yaml"
  yq -i '.upf.pfcp.server = [{"dev": "eth0"}]'                         "$OUT/upf.yaml"
  # gNB must send N3 traffic to the published port on the host, not to the container IP
  yq -i '.upf.gtpu.server = [{"dev": "eth0", "advertise": strenv(HOST_IP)}]' "$OUT/upf.yaml"
else
  # k8s: AMF and UPF run with hostNetwork, so they bind the node IP
  yq -i '.amf.ngap.server = [{"address": strenv(HOST_IP)}]'            "$OUT/amf.yaml"
  yq -i '.amf.sbi.server  = [{"address": strenv(HOST_IP), "port": 7777}]' "$OUT/amf.yaml"
  yq -i '.smf.pfcp.client.upf = [{"address": strenv(HOST_IP)}]'        "$OUT/smf.yaml"
  yq -i '.upf.pfcp.server = [{"address": strenv(HOST_IP)}]'            "$OUT/upf.yaml"
  yq -i '.upf.gtpu.server = [{"address": strenv(HOST_IP)}]'            "$OUT/upf.yaml"
fi
echo "configs written to $OUT"
```

`cnf/docker/docker-compose.yml`:

```yaml
name: open5gs

x-nf: &nf
  image: open5gs:local
  restart: unless-stopped
  networks: [core]
  volumes: ["../configs/docker:/etc/open5gs:ro"]
  depends_on: [nrf]

services:
  mongodb:
    image: mongo:8.0
    restart: unless-stopped
    networks: [core]
    volumes: ["mongo-data:/data/db"]

  nrf:  { <<: *nf, depends_on: [], command: ["open5gs-nrfd",  "-c", "/etc/open5gs/nrf.yaml"] }
  scp:  { <<: *nf, command: ["open5gs-scpd",  "-c", "/etc/open5gs/scp.yaml"] }
  ausf: { <<: *nf, command: ["open5gs-ausfd", "-c", "/etc/open5gs/ausf.yaml"] }
  udm:  { <<: *nf, command: ["open5gs-udmd",  "-c", "/etc/open5gs/udm.yaml"] }
  udr:  { <<: *nf, depends_on: [nrf, mongodb], command: ["open5gs-udrd", "-c", "/etc/open5gs/udr.yaml"] }
  pcf:  { <<: *nf, depends_on: [nrf, mongodb], command: ["open5gs-pcfd", "-c", "/etc/open5gs/pcf.yaml"] }
  nssf: { <<: *nf, command: ["open5gs-nssfd", "-c", "/etc/open5gs/nssf.yaml"] }
  bsf:  { <<: *nf, command: ["open5gs-bsfd",  "-c", "/etc/open5gs/bsf.yaml"] }
  smf:  { <<: *nf, command: ["open5gs-smfd",  "-c", "/etc/open5gs/smf.yaml"] }

  amf:
    <<: *nf
    command: ["open5gs-amfd", "-c", "/etc/open5gs/amf.yaml"]
    ports: ["38412:38412/sctp"]          # N2

  upf:
    <<: *nf
    depends_on: []
    command: ["open5gs-upfd", "-c", "/etc/open5gs/upf.yaml"]
    cap_add: [NET_ADMIN]
    devices: ["/dev/net/tun:/dev/net/tun"]
    sysctls: { net.ipv4.ip_forward: 1 }
    ports: ["2152:2152/udp"]             # N3

networks:
  core: { driver: bridge }

volumes:
  mongo-data: {}
```

Launch, build, run:

```bash
cd ~/Documents/Repositories/advanced5G
multipass launch 22.04 --name cnf-host --cpus 3 --memory 4G --disk 30G \
  --cloud-init cnf/cloud-init/cnf-host.yaml --timeout 1200
multipass mount "$PWD" cnf-host:/home/ubuntu/advanced5G
source scripts/env.sh

multipass exec cnf-host -- bash -c '
  cd advanced5G/cnf/docker && docker build -t open5gs:local . &&
  docker run --rm --entrypoint dpkg-query open5gs:local -W "open5gs-*"'   # record versions
multipass exec cnf-host -- bash advanced5G/cnf/scripts/render-cnf-configs.sh docker $CNF_IP
multipass exec cnf-host -- docker compose -f advanced5G/cnf/docker/docker-compose.yml up -d

# subscribers: run the same script inside the MongoDB container (it has mongosh + bash)
multipass exec cnf-host -- bash -c "
  cd advanced5G && curl -fsSL -o /tmp/open5gs-dbctl https://raw.githubusercontent.com/open5gs/open5gs/main/misc/db/open5gs-dbctl &&
  docker compose -f cnf/docker/docker-compose.yml cp /tmp/open5gs-dbctl mongodb:/tmp/open5gs-dbctl &&
  docker compose -f cnf/docker/docker-compose.yml cp common/scripts/provision-subscribers.sh mongodb:/tmp/p.sh &&
  docker compose -f cnf/docker/docker-compose.yml exec -e K=$K -e OPC=$OPC mongodb bash -c 'chmod +x /tmp/open5gs-dbctl && bash /tmp/p.sh 1000'"

# checks
multipass exec cnf-host -- docker compose -f advanced5G/cnf/docker/docker-compose.yml ps
multipass exec cnf-host -- docker compose -f advanced5G/cnf/docker/docker-compose.yml logs smf | grep -i "pfcp associated"
multipass exec ran-vm -- bash advanced5G/common/scripts/configure-ueransim.sh $CNF_IP
```

### 9.5 Scenario S3: CNF on Kubernetes (k3s on `cnf-host`)

Stop Docker's stack first so the two runtimes never compete for the same VM:

```bash
# 1. While Docker is still running: render k8s configs (reads defaults from the image) and export the image
multipass exec cnf-host -- docker compose -f advanced5G/cnf/docker/docker-compose.yml down
multipass exec cnf-host -- bash advanced5G/cnf/scripts/render-cnf-configs.sh k8s $CNF_IP
multipass exec cnf-host -- bash -c 'docker save open5gs:local -o /tmp/open5gs.tar'

# 2. Stop Docker, install k3s, import the same image into k3s's containerd
multipass exec cnf-host -- sudo systemctl stop docker docker.socket
multipass exec cnf-host -- bash -c 'curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="--disable traefik --write-kubeconfig-mode 644" sh -'
multipass exec cnf-host -- sudo k3s ctr images import /tmp/open5gs.tar
```

`cnf/scripts/render-k8s.sh` generates a Deployment + Service for every SBI-only NF:

```bash
#!/usr/bin/env bash
set -euo pipefail
OUT=$(cd "$(dirname "$0")/../k8s" && pwd)/open5gs.yaml
: > "$OUT"
for nf in nrf scp smf ausf udm udr pcf nssf bsf; do
cat >> "$OUT" <<EOF
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: $nf, namespace: open5gs, labels: {app: $nf, tier: core}}
spec:
  replicas: 1
  selector: {matchLabels: {app: $nf}}
  template:
    metadata: {labels: {app: $nf, tier: core}}
    spec:
      containers:
      - name: $nf
        image: open5gs:local
        imagePullPolicy: Never
        command: ["open5gs-${nf}d", "-c", "/etc/open5gs/$nf.yaml"]
        ports: [{containerPort: 7777, name: sbi}]
        readinessProbe: {tcpSocket: {port: 7777}, periodSeconds: 1}
        volumeMounts: [{name: cfg, mountPath: /etc/open5gs}]
      volumes: [{name: cfg, configMap: {name: open5gs-config}}]
---
apiVersion: v1
kind: Service
metadata: {name: $nf, namespace: open5gs}
spec:
  selector: {app: $nf}
  ports: [{name: sbi, port: 7777}]
EOF
done
echo "wrote $OUT"
```

`cnf/k8s/amf-upf-mongo.yaml` (hand-written: the NFs with special networking, plus the database):

```yaml
apiVersion: apps/v1
kind: Deployment
metadata: {name: amf, namespace: open5gs, labels: {app: amf, tier: core}}
spec:
  replicas: 1
  strategy: {type: Recreate}          # only one pod can bind the node's N2 address
  selector: {matchLabels: {app: amf}}
  template:
    metadata: {labels: {app: amf, tier: core}}
    spec:
      hostNetwork: true
      dnsPolicy: ClusterFirstWithHostNet   # still resolves Services such as "scp"
      containers:
      - name: amf
        image: open5gs:local
        imagePullPolicy: Never
        command: ["open5gs-amfd", "-c", "/etc/open5gs/amf.yaml"]
        readinessProbe: {tcpSocket: {port: 7777}, periodSeconds: 1}
        volumeMounts: [{name: cfg, mountPath: /etc/open5gs}]
      volumes: [{name: cfg, configMap: {name: open5gs-config}}]
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: upf, namespace: open5gs, labels: {app: upf, tier: core}}
spec:
  replicas: 1
  strategy: {type: Recreate}
  selector: {matchLabels: {app: upf}}
  template:
    metadata: {labels: {app: upf, tier: core}}
    spec:
      hostNetwork: true
      containers:
      - name: upf
        image: open5gs:local
        imagePullPolicy: Never
        command: ["open5gs-upfd", "-c", "/etc/open5gs/upf.yaml"]
        securityContext: {privileged: true}   # lab shortcut; least privilege = NET_ADMIN + tun device
        readinessProbe: {exec: {command: ["ip", "link", "show", "ogstun"]}, periodSeconds: 1}
        volumeMounts:
        - {name: cfg, mountPath: /etc/open5gs}
        - {name: tun, mountPath: /dev/net/tun}
      volumes:
      - {name: cfg, configMap: {name: open5gs-config}}
      - {name: tun, hostPath: {path: /dev/net/tun, type: CharDevice}}
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: mongodb, namespace: open5gs, labels: {app: mongodb, tier: db}}
spec:
  replicas: 1
  strategy: {type: Recreate}
  selector: {matchLabels: {app: mongodb}}
  template:
    metadata: {labels: {app: mongodb, tier: db}}
    spec:
      containers:
      - name: mongodb
        image: mongo:8.0
        ports: [{containerPort: 27017}]
        volumeMounts: [{name: data, mountPath: /data/db}]
      volumes: [{name: data, persistentVolumeClaim: {claimName: mongo-data}}]
---
apiVersion: v1
kind: Service
metadata: {name: mongodb, namespace: open5gs}
spec:
  selector: {app: mongodb}
  ports: [{port: 27017}]
```

`cnf/k8s/mongo-pvc.yaml` (kept in its own file so tearing down the core never deletes subscriber data):

```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata: {name: mongo-data, namespace: open5gs}
spec:
  accessModes: [ReadWriteOnce]
  storageClassName: local-path        # k3s default provisioner
  resources: {requests: {storage: 2Gi}}
```

Deploy:

```bash
multipass exec cnf-host -- bash -c '
  cd advanced5G/cnf &&
  bash scripts/render-k8s.sh &&
  kubectl create namespace open5gs --dry-run=client -o yaml | kubectl apply -f - &&
  kubectl -n open5gs create configmap open5gs-config --from-file=configs/k8s/ \
     --dry-run=client -o yaml | kubectl apply -f - &&
  kubectl apply -f k8s/mongo-pvc.yaml -f k8s/amf-upf-mongo.yaml -f k8s/open5gs.yaml &&
  kubectl -n open5gs wait --for=condition=Ready pod --all --timeout=180s &&
  kubectl -n open5gs get pods -o wide'

# subscribers
multipass exec cnf-host -- bash -c "
  cd advanced5G && curl -fsSL -o /tmp/open5gs-dbctl https://raw.githubusercontent.com/open5gs/open5gs/main/misc/db/open5gs-dbctl &&
  POD=\$(kubectl -n open5gs get pod -l app=mongodb -o jsonpath='{.items[0].metadata.name}') &&
  kubectl -n open5gs cp /tmp/open5gs-dbctl \$POD:/tmp/open5gs-dbctl &&
  kubectl -n open5gs cp common/scripts/provision-subscribers.sh \$POD:/tmp/p.sh &&
  kubectl -n open5gs exec \$POD -- env K=$K OPC=$OPC bash -c 'chmod +x /tmp/open5gs-dbctl && bash /tmp/p.sh 1000'"

multipass exec cnf-host -- kubectl -n open5gs logs deploy/smf | grep -i "pfcp associated"
multipass exec ran-vm -- bash advanced5G/common/scripts/configure-ueransim.sh $CNF_IP
```

Switching back to S2 later: `kubectl delete ns open5gs; sudo systemctl stop k3s; /usr/local/bin/k3s-killall.sh; sudo systemctl start docker`.

### 9.6 (Optional) Scenario S0: native baseline (`aio-vm`)

Same as `cp-vm.yaml`, plus `open5gs-upf` in the package list and the `upf-vm` sysctl/NAT lines. Configure with `configure-cp.sh` using `CP_IP=$AIO_IP` and `UPF_IP=127.0.0.7` (UPF stays on loopback for N4), then bind only the UPF's N3 to `$AIO_IP`:

```bash
multipass exec aio-vm -- sudo bash -c "yq -i '.upf.gtpu.server = [{\"address\": \"$AIO_IP\"}]' /etc/open5gs/upf.yaml && systemctl restart open5gs-upfd"
```

---

## 10. Smoke test (end-to-end check)

Run after setting up any scenario. Use two terminals.

```bash
# Terminal 1: gNB
multipass exec ran-vm -- /opt/UERANSIM/build/nr-gnb -c /opt/UERANSIM/config/testbed-gnb.yaml
#   expect: "NG Setup procedure is successful"

# Terminal 2: one UE
multipass exec ran-vm -- sudo /opt/UERANSIM/build/nr-ue -c /opt/UERANSIM/config/testbed-ue.yaml
#   expect: "Initial Registration is successful" and
#           "Connection setup for PDU session[1] is successful, TUN interface[uesimtun0, 10.45.0.x] is up"

# Terminal 3: traffic through the 5G tunnel
multipass exec ran-vm -- ping -I uesimtun0 -c 4 $DN_IP
multipass exec ran-vm -- ping -I uesimtun0 -c 4 8.8.8.8
multipass exec ran-vm -- iperf3 -c $DN_IP -B $(multipass exec ran-vm -- ip -4 -o addr show uesimtun0 | awk '{print $4}' | cut -d/ -f1) -t 5
```

Many UEs at once: `sudo nr-ue -c testbed-ue.yaml -n 50` (IMSIs increment automatically; interfaces `uesimtun0..49`). Check the CLI with `nr-cli --dump` and `nr-cli imsi-999700000000001 -e status`.

---

## 11. Experiments and measurement methodology

General rules for every experiment:

- **n = 10** repetitions minimum per (experiment, scenario, parameter). Report mean, standard deviation, median, p95, and 95% confidence interval.
- Interleave scenarios (S1, S2, S3, S1, S2, S3, ...) instead of running all S1 first.
- Before each session: Mac on power, `caffeinate -dims &`, OrbStack stopped, other apps closed, 2 minutes idle after starting the core.
- Store raw outputs under `results/<experiment>/<scenario>/<timestamp>/` with a `metadata.json` (section 12).

### Shared measurement scripts

`measurements/probe-ready.sh` (runs **on ran-vm**; blocks until the core gives a UE a working PDU session):

```bash
#!/usr/bin/env bash
U=/opt/UERANSIM/build; C=/opt/UERANSIM/config
while true; do
  sudo pkill -f nr-ue; pkill -f nr-gnb
  $U/nr-gnb -c $C/testbed-gnb.yaml > /tmp/gnb.log 2>&1 &
  sleep 0.5
  if grep -q "NG Setup procedure is successful" /tmp/gnb.log; then
    timeout 10 sudo $U/nr-ue -c $C/testbed-ue.yaml 2>&1 | grep -m1 -q "TUN interface" && break
  fi
done
sudo pkill -f nr-ue; pkill -f nr-gnb; exit 0
```

`measurements/collect-resources.sh` (runs **inside the VM that hosts the NFs**: `cp-vm` + `upf-vm`, or `cnf-host`). Containers are ordinary Linux processes on their host, so the same `pidstat` command measures NFs in every scenario:

```bash
#!/usr/bin/env bash
# usage: collect-resources.sh <seconds> <outdir>
DUR=${1:-60}; OUT=${2:-.}; mkdir -p "$OUT"
pidstat -h -u -r -C 'open5gs|mongod' 1 "$DUR" > "$OUT/pidstat-$(hostname).txt" &
vmstat 1 "$DUR" > "$OUT/vmstat-$(hostname).txt" &
free -m > "$OUT/free-start-$(hostname).txt"
wait
free -m > "$OUT/free-end-$(hostname).txt"
```

Host-level view (on the Mac), the total cost of each scenario including guest kernels and runtimes:

```bash
# Multipass VMs on Apple Silicon run as qemu-system-aarch64 processes (one per VM)
while sleep 1; do date +%s; ps -axo pid,rss,%cpu,command | grep '[q]emu-system' ; done > results/.../host-ps.txt
```

### E1: Deployment and startup time (RQ2)

| Variant | VNF (S1) | Docker (S2) | k8s (S3) |
|---------|----------|-------------|----------|
| **Provisioning** (from nothing, packages cached as much as possible) | `multipass launch` + cloud-init + configure | `docker build` + `compose up` | k3s install + `kubectl apply` |
| **Warm start** (main metric) | `multipass stop cp-vm upf-vm` → `multipass start cp-vm upf-vm` | `docker compose down` → `up -d` (volume kept) | `kubectl delete -f k8s/open5gs.yaml -f k8s/amf-upf-mongo.yaml` (`mongo-pvc.yaml` kept) → `kubectl apply ...` |
| **Single NF restart** | `systemctl restart open5gs-amfd` | `docker compose restart amf` | `kubectl rollout restart deploy/amf` |

Metric: time from issuing the start command to `probe-ready.sh` returning (core actually serving a UE). Also log intermediate times: VM booted / container started / pod Ready.

`measurements/measure-startup.sh` (runs **on the Mac**):

```bash
#!/usr/bin/env bash
# usage: measure-startup.sh vnf|docker|k8s <runs>
set -u; SCEN=$1; RUNS=${2:-10}
CF=advanced5G/cnf/docker/docker-compose.yml
case $SCEN in
  vnf)    STOP="multipass stop cp-vm upf-vm";     START="multipass start cp-vm upf-vm" ;;
  docker) STOP="multipass exec cnf-host -- docker compose -f $CF down"
          START="multipass exec cnf-host -- docker compose -f $CF up -d" ;;
  k8s)    K="kubectl -n open5gs"; F="-f advanced5G/cnf/k8s/open5gs.yaml -f advanced5G/cnf/k8s/amf-upf-mongo.yaml"
          STOP="multipass exec cnf-host -- kubectl delete $F --ignore-not-found --wait=true"
          START="multipass exec cnf-host -- kubectl apply $F" ;;
esac
OUT=results/E1-startup/$SCEN/$(date +%Y%m%dT%H%M%S); mkdir -p "$OUT"
echo "run,seconds" > "$OUT/startup.csv"
for r in $(seq 1 "$RUNS"); do
  $STOP >/dev/null 2>&1; sleep 10
  t0=$(python3 -c 'import time; print(time.time())')
  $START >/dev/null 2>&1
  multipass exec ran-vm -- bash advanced5G/measurements/probe-ready.sh
  t1=$(python3 -c 'import time; print(time.time())')
  echo "$r,$(python3 -c "print(round($t1-$t0,3))")" | tee -a "$OUT/startup.csv"
done
```

The PVC lives in `mongo-pvc.yaml` and is never deleted, so subscribers survive every run (same as the Docker volume and the VM disk). `multipass exec` adds a roughly constant ~0.2–0.5 s; report it as measurement resolution.

### E2: Resource footprint (RQ1)

States: (a) idle, 2 min after start, no UEs; (b) control-plane load: 200 UEs registered; (c) user-plane load: 1 UE with `iperf3 -u -b 50M`.

Collect for 60 s each:

- NF-level CPU and RSS per process: `collect-resources.sh` (same tool in all scenarios).
- VM-level: `free`, `vmstat` in guest.
- Host-level: RSS and %CPU of each `qemu-system-aarch64` process on the Mac.
- Disk: VM disk usage (`multipass info`, `df -h /` in guest) vs `docker image ls` / `crictl images` (+ per-NF images built with `--build-arg PACKAGES=open5gs-amf` etc.).

Report per NF and total per scenario. The interesting result is usually: per-NF RSS is nearly identical (same binaries), while VM-level/host-level overhead differs (guest kernels, systemd, container runtime, kubelet).

### E3: Control-plane performance (RQ3)

Parameters: number of UEs registering at once N ∈ {1, 10, 50, 100, 200, 500}.
Metrics per UE: **registration latency** (Registration Request → Registration Accept) and **PDU session setup latency** (PDU Session Establishment Request → Accept); success rate; AMF/SMF CPU during the burst.

Capture on `ran-vm` (same clock and vantage point for every scenario). `measurements/run-cp-load.sh` (on ran-vm):

```bash
#!/usr/bin/env bash
# usage: run-cp-load.sh <num_ues> <outdir>
set -u; N=$1; OUT=$2; mkdir -p "$OUT"
U=/opt/UERANSIM/build; C=/opt/UERANSIM/config
sudo pkill -f nr-ue; pkill -f nr-gnb; sleep 1
tshark -i any -f "sctp port 38412" -w "$OUT/n2.pcapng" -q 2>/dev/null & sleep 2
$U/nr-gnb -c $C/testbed-gnb.yaml > "$OUT/gnb.log" 2>&1 & sleep 2
sudo timeout $((20 + N / 5)) $U/nr-ue -c $C/testbed-ue.yaml -n "$N" > "$OUT/ue.log" 2>&1
sudo pkill -f nr-ue; pkill -f nr-gnb; sleep 1; pkill tshark
python3 "$(dirname "$0")/parse-ngap.py" "$OUT/n2.pcapng" > "$OUT/latency.csv"
```

`measurements/parse-ngap.py`:

```python
#!/usr/bin/env python3
"""Per-UE NAS procedure latencies from an N2 (NGAP) capture.
usage: parse-ngap.py n2.pcapng > latency.csv
Requires NEA0 (null ciphering) so tshark can read NAS inside protected messages."""
import csv, json, subprocess, sys
from collections import defaultdict

MM = {0x41: "reg_req", 0x42: "reg_acc"}     # 5GMM Registration Request / Accept
SM = {0xC1: "pdu_req", 0xC2: "pdu_acc"}     # 5GSM PDU Session Establishment Req / Accept

def find(o, key):
    if isinstance(o, dict):
        for k, v in o.items():
            if k == key:
                yield from (v if isinstance(v, list) else [v])
            else:
                yield from find(v, key)
    elif isinstance(o, list):
        for i in o:
            yield from find(i, key)

raw = subprocess.run(
    ["tshark", "-r", sys.argv[1], "-Y", "ngap", "-T", "json", "--no-duplicate-keys",
     "-o", "nas-5gs.null_decipher:TRUE"],
    capture_output=True, text=True, check=True).stdout
ev = defaultdict(dict)
for pkt in json.loads(raw):
    layers = pkt["_source"]["layers"]
    t = float(next(find(layers["frame"], "frame.time_epoch")))
    pdus = layers["ngap"] if isinstance(layers["ngap"], list) else [layers["ngap"]]
    for pdu in pdus:                         # SCTP may bundle several NGAP messages
        ids = list(find(pdu, "ngap.RAN_UE_NGAP_ID"))
        if not ids:
            continue
        ue = ids[0]
        for v in find(pdu, "nas_5gs.mm.message_type"):
            name = MM.get(int(v, 0))
            if name: ev[ue].setdefault(name, t)
        for v in find(pdu, "nas_5gs.sm.message_type"):
            name = SM.get(int(v, 0))
            if name: ev[ue].setdefault(name, t)

w = csv.writer(sys.stdout)
w.writerow(["ran_ue_ngap_id", "registration_ms", "pdu_session_ms"])
ok = 0
for ue, e in sorted(ev.items(), key=lambda kv: int(kv[0])):
    reg = (e["reg_acc"] - e["reg_req"]) * 1000 if {"reg_req", "reg_acc"} <= e.keys() else ""
    pdu = (e["pdu_acc"] - e["pdu_req"]) * 1000 if {"pdu_req", "pdu_acc"} <= e.keys() else ""
    ok += reg != ""
    w.writerow([ue, f"{reg:.3f}" if reg != "" else "", f"{pdu:.3f}" if pdu != "" else ""])
print(f"{ok}/{len(ev)} UEs completed registration", file=sys.stderr)
```

Note: between runs the AMF keeps old UE contexts for the same IMSIs. That is identical across scenarios, but for fully clean runs restart the AMF between runs and mention which you chose.

### E4: User-plane performance (RQ4)

With one UE up (`uesimtun0`), from `ran-vm` (`measurements/run-up.sh`):

```bash
UE_IP=$(ip -4 -o addr show uesimtun0 | awk '{print $4}' | cut -d/ -f1)
ping -I uesimtun0 -c 200 -i 0.05 $DN_IP           > "$OUT/rtt.txt"         # RTT, jitter
iperf3 -c $DN_IP -B $UE_IP -t 30 -J               > "$OUT/tcp.json"        # TCP throughput
iperf3 -c $DN_IP -B $UE_IP -u -b 50M -t 30 -J     > "$OUT/udp-50M.json"    # loss, jitter at fixed rate
```

Run `collect-resources.sh` on the UPF host at the same time and report **UPF CPU % per 10 Mbit/s** as well as raw throughput.

Baselines to report alongside: `ran-vm → dn-vm` without the 5G tunnel (plain `iperf3 -c $DN_IP`). Important: UERANSIM's user plane is a userspace tunnel and often saturates before the UPF does. If all scenarios hit the same ceiling, say so and rely on latency, loss at a fixed rate, and UPF CPU cost instead of maximum throughput.

### E5: Scalability (RQ5)

1. **Capacity:** increase N in E3 until registration success < 99% or p95 latency exceeds 1 s. Record the knee point per scenario.
2. **Scale-out time:**
   - S3: `kubectl -n open5gs scale deploy/ausf --replicas=3`, time until all replicas Ready and serving. Then an HPA (Horizontal Pod Autoscaler): `kubectl -n open5gs autoscale deploy/ausf --cpu-percent=50 --min=1 --max=3` (needs CPU requests on the pod) while running E3 with large N.
   - S1: launch an extra VM running only AUSF (cloud-init with `open5gs-ausf`, pointing to the SCP on `cp-vm`), time until it registers at the NRF.
3. **Discussion points:** AMF, SMF and UPF in Open5GS keep per-UE state in memory, so they cannot simply be replicated behind a Service. Also, kube-proxy balances per TCP connection, and HTTP/2 keeps connections open, so extra replicas may receive little traffic without a service mesh. Both are good findings for "how cloud-native is this 5GC really?".

### E6: Resilience (RQ6)

| Fault | VNF (S1) | Docker (S2) | k8s (S3) |
|-------|----------|-------------|----------|
| NF process crash | `sudo pkill -9 open5gs-amfd` (systemd restarts it; check `systemctl show -p Restart open5gs-amfd`) | `docker compose kill amf` (restart policy) | `kubectl -n open5gs delete pod -l app=amf` |
| Same for UPF and SMF | as above | as above | as above |
| Host / VM failure | `multipass stop --force cp-vm`, then start | `multipass stop --force cnf-host` | same (single node: no rescheduling; see section 15) |

Metrics: time until NF is back (port listening / pod Ready), time until a **new** UE can register (`probe-ready.sh`), and what happens to an **existing** session: run `ping -I uesimtun0 -i 0.1 $DN_IP` throughout and count lost packets. Expected: an AMF crash does not interrupt user-plane traffic (control/user plane separation), while a UPF crash does. Show it with data.

### E7: Lifecycle operations (RQ2, RQ7)

- **Configuration change** (e.g. change the NSSF or AMF config): VNF = edit YAML + `systemctl restart`; Docker = edit + `compose up -d`; k8s = update ConfigMap + `kubectl rollout restart`. Measure service interruption with the continuous ping + periodic registration probe.
- **Version upgrade / rollback** (if a newer Open5GS appears during the project, or rebuild an older one from source): compare steps, time, downtime, and how rollback works (`kubectl rollout undo` vs VM snapshot `multipass snapshot` / `multipass restore`).

### E8: Operations (qualitative, RQ7)

Score each scenario on a fixed rubric: number of manual steps to deploy, lines of configuration, number of files touched for a change, built-in health checks, log access (`journalctl` vs `docker logs` vs `kubectl logs`), metrics (Open5GS Prometheus endpoints on ports 9090–9093), and skills required. Keep the rubric in `docs/` and apply it identically.

### Experiment matrix (summary)

| Exp | S0 | S1 | S2 | S3 | Repetitions | Main output |
|-----|----|----|----|----|-------------|-------------|
| E1 Startup | ○ | ● | ● | ● | 10 | seconds to service |
| E2 Resources | ○ | ● | ● | ● | 3 × 60 s per state | CPU %, RSS MB, disk MB |
| E3 Control plane | ○ | ● | ● | ● | 10 per N | latency distribution, success rate |
| E4 User plane | ○ | ● | ● | ● | 10 | RTT, throughput, UPF CPU / Mbit |
| E5 Scalability | | ● | | ● | 5 | knee N, scale-out seconds |
| E6 Resilience | | ● | ● | ● | 10 per fault | recovery seconds, packets lost |
| E7 Lifecycle | | ● | ● | ● | 5 | downtime, steps |
| E8 Operations | | ● | ● | ● | 1 | rubric scores |

● required, ○ optional baseline

---

## 12. Results format and metadata

Every result directory gets a `metadata.json` written by `measurements/collect-metadata.sh` (run on the Mac):

```bash
#!/usr/bin/env bash
# usage: collect-metadata.sh <outdir> <scenario>
OUT=$1; SCEN=$2
jq -n \
  --arg scenario "$SCEN" \
  --arg date "$(date -u +%FT%TZ)" \
  --arg mac "$(sysctl -n machdep.cpu.brand_string) / $(sw_vers -productVersion)" \
  --arg multipass "$(multipass version | head -1)" \
  --arg vms "$(multipass list --format json | jq -c '.list')" \
  --arg open5gs "$(multipass exec ${3:-cp-vm} -- dpkg-query -W 'open5gs-*' 2>/dev/null | tr '\n' ';')" \
  --arg ueransim "$(multipass exec ran-vm -- git -C /opt/UERANSIM describe --tags)" \
  '{scenario:$scenario, date:$date, host:$mac, multipass:$multipass, vms:$vms, open5gs:$open5gs, ueransim:$ueransim}' \
  > "$OUT/metadata.json"
```

For S2/S3 pass `cnf-host` as the third argument and query the image instead (`docker run --rm --entrypoint dpkg-query open5gs:local -W 'open5gs-*'`). Analysis notebooks/scripts read only from `results/`, never from hand-copied numbers.

---

## 13. Threats to validity

Discuss these explicitly in the report:

1. **Everything runs on one laptop under Apple's hypervisor.** In S2/S3 the containers run inside a VM (`cnf-host`). This matches how Kubernetes usually runs in public clouds (on VMs), but it is not "containers on bare metal". If you get access to a Linux x86 server, repeat E2–E4 there with KVM/libvirt VMs vs bare-metal Docker/k3s.
2. **Shared host noise.** macOS background activity and thermal throttling. Mitigate with interleaving, repetitions, `caffeinate`, power adapter, and by reporting variance.
3. **Traffic generator limits.** UERANSIM's userspace user plane caps throughput; the gNB/UE simulator also consumes CPU on `ran-vm`. Same in every scenario, but it hides differences at the top end.
4. **Networking differences are part of the treatment.** Docker's port publishing (DNAT + a second NAT) and k8s `hostNetwork` are different data paths. That is real CNF cost, but state which path each scenario used.
5. **Granularity mismatch.** S1 packs 10 NFs into one VM, while S2/S3 use one container per NF. S1b (VM per NF) addresses this for resources and density.
6. **Open5GS is not fully cloud-native.** Stateful AMF/SMF/UPF limit horizontal scaling, so scalability results reflect the implementation as much as the deployment model.
7. **Simplified MANO.** No ETSI-compliant NFVO/VNFM on the VNF side, so orchestration effort is compared against scripts, not OSM/OpenStack.
8. **Timing resolution.** `multipass exec` and probe loops add sub-second overhead; report resolution and avoid over-interpreting differences below it.

---

## 14. Troubleshooting

| Symptom | Check / fix |
|---------|-------------|
| gNB: `SCTP could not connect` / no NG Setup | AMF listening? S1: `sudo ss -lnp --sctp` on `cp-vm`. S2: `lsmod \| grep sctp` on `cnf-host`, `sudo modprobe sctp`, check port `38412/sctp` in `docker compose ps`. If SCTP DNAT fails, set `network_mode: host` for `amf` and point the gNB at `CNF_IP`. |
| UE: Registration Reject / authentication failure | Subscriber missing (`open5gs-dbctl showall`), K/OPc mismatch, PLMN must be 999/70, slice SST 1, DNN `internet`. |
| UE registered but no PDU session | SMF ↔ UPF: look for `PFCP associated` in SMF log; UDP 8805 reachable; SMF `pfcp.client.upf` address correct. |
| PDU session up but no ping | On the UPF host: `ip -br addr show ogstun`, `sysctl net.ipv4.ip_forward`, `iptables -t nat -S POSTROUTING`. Capture N3: `sudo tshark -i any -f "udp port 2152"` on `ran-vm`. Wrong destination IP for GTP-U means the UPF `gtpu` address/`advertise` is wrong. |
| NFs not registering with NRF (CNF) | Names in `advertise` / SCP URI must match Service or Compose names; `kubectl -n open5gs logs deploy/nrf`, `docker compose logs nrf`. Check config key names against the sample YAML in your installed version (`/etc/open5gs/*.yaml`). |
| `docker build` fails in a package post-install script | Build Open5GS from source in a multi-stage Dockerfile at the same git tag as the PPA version (see Open5GS "Building from sources" guide). |
| MongoDB crashes with "Illegal instruction" | MongoDB 8.0 on arm64 needs ARMv8.2-A; Apple Silicon under native virtualization is fine, but not under x86 emulation. |
| VM IPs changed after a restart | `source scripts/env.sh` again and re-run the configure / render scripts. |
| `multipass mount` permission errors | Give `multipassd` Full Disk Access (macOS Privacy & Security). |
| k3s pods cannot reach each other after Docker was used | Stop Docker (`sudo systemctl stop docker docker.socket`) and restart k3s; Docker's iptables `FORWARD` policy can interfere. |

---

## 15. Optional extensions

- **Real NFV MANO:** OpenStack (VIM) + ETSI OSM (NFVO/VNFM) or OpenStack Tacker, deploying the S1 VMs from VNF descriptors. Needs an x86 server; very good for the "architecture" part of the report.
- **KubeVirt:** run the VNF VMs inside Kubernetes, so both models share one orchestrator.
- **Multus CNI:** give AMF and UPF pods dedicated N2/N3/N6 interfaces instead of `hostNetwork` (closer to production).
- **Multi-node k3s:** add a second `cnf-host` to test rescheduling after node failure (E6 host failure).
- **Service mesh (Linkerd/Istio):** fix HTTP/2 load balancing for scaled SBI NFs; measure its overhead.
- **eUPF (eBPF/XDP UPF):** swap the user plane and compare UPF CPU cost.
- **Observability stack:** Prometheus + Grafana scraping Open5GS metrics (ports 9090–9093) and node exporters in every VM.
- **Quick dev environment:** community projects such as `herlesupreeth/docker_open5gs`, Gradiant's Open5GS/UERANSIM Helm charts, or `niloysh/open5gs-k8s` are useful references, but keep your own image and configs for measurements so versions stay identical.

---

## 16. References

- Open5GS quickstart: <https://open5gs.org/open5gs/docs/guide/01-quickstart/>
- Open5GS sample configs (all options, including `dev` and `advertise`): <https://github.com/open5gs/open5gs/tree/main/configs/open5gs>
- UERANSIM: <https://github.com/aligungr/UERANSIM> (wiki: installation and usage)
- Gradiant 5G Helm charts: <https://github.com/gradiant/5g-charts>
- open5gs-k8s manifests (Multus/OVS reference): <https://github.com/niloysh/open5gs-k8s>
- Multipass docs: <https://documentation.ubuntu.com/multipass/>
- k3s docs: <https://docs.k3s.io>
- 3GPP TS 23.501 (5G System architecture), TS 23.502 (procedures), TS 38.413 (NGAP), TS 24.501 (5G NAS), TS 29.244 (PFCP)
- ETSI GS NFV 002 (NFV architectural framework), ETSI GS NFV-IFA 029 (cloud-native VNFs / containers)
