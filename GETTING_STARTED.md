# advanced5G: Getting started

This guide covers how to clone the repository, build the testbed on your Mac, check that it works, run
the experiments, and find the rest of the documentation.

**Project:** Network Function Virtualization and Cloud-Native 5G Core Architectures.
We compare the same 5G Core (Open5GS 2.8.0) deployed in two ways:

| Scenario | Packaging | Runs in |
|----------|-----------|---------|
| **S1 – VNF** (Virtualized Network Functions) | Network functions (NFs) as systemd services in VMs | `cp-vm` (control plane + MongoDB) and `upf-vm` (user plane) |
| **S2 – CNF** (Containerized Network Functions) | One container per NF, Docker Compose | `cnf-host` |

Both scenarios use the same traffic generator (UERANSIM gNB + UEs in `ran-vm`) and the same data network
(iperf3 server in `dn-vm`). Only one scenario runs at a time.

---

## 1. Prerequisites

| Requirement | Notes |
|-------------|-------|
| Mac with Apple Silicon (arm64) | The testbed was built on an Apple M5 with 16 GB RAM and macOS 26.6. |
| Free RAM and CPU | Running VMs need about 7 GB of RAM and 6 vCPUs (the shared VMs plus one scenario). |
| Free disk | VM disks are sparse. The core VMs used about 11 GB in total; plan for at least 20 GB free. |
| [Homebrew](https://brew.sh) | Used to install Lima and jq. **No `sudo` is needed.** |
| `git`, `python3` | `python3` is only used by `analysis/summarize.py`, which needs the standard library only. |
| Internet access | The VMs install Ubuntu packages, Open5GS, MongoDB and Docker, and build UERANSIM from source. |

Install the tools:

```bash
brew install lima jq
limactl --version        # tested with Lima 2.3
```

> **OrbStack / other VMs:** if you have OrbStack or another local VM manager running, it adds background
> load. That's fine for development, but stop it before taking measurements if you can.

---

## 2. Clone the repository

```bash
mkdir -p ~/Documents/Repositories && cd ~/Documents/Repositories
git clone https://github.com/aloix123/advanced5G.git
cd advanced5G
```

`main` is the main branch. Every command below runs **on the Mac, from the repository root**, in zsh or
bash.

The repository is mounted read-write **at the same path inside every VM**. Because of that, `$REPO` and
all script paths work the same on the Mac and in the guests, and results written inside a VM appear
directly in your checkout.

---

## 3. Build the testbed (≈ 15 min, one time)

### 3.1 Create the VMs

Each line creates, boots and provisions one VM with Lima (Apple Virtualization.framework, network
`lima:user-v2`). The lines can run in parallel:

```bash
for v in ran-vm dn-vm cp-vm upf-vm cnf-host ausf-vm; do bash scripts/create-vms.sh $v & done; wait
```

| VM | vCPU / RAM / disk | Used by | Contents |
|----|-------------------|---------|----------|
| `ran-vm` | 2 / 2 GB / 15 GB | all | UERANSIM v3.3.0 (gNB + UEs), tshark, iperf3 client |
| `dn-vm` | 1 / 1 GB / 5 GB | all | iperf3 server (data network) |
| `cp-vm` | 2 / 3 GB / 15 GB | S1 | Open5GS control plane + MongoDB 8.0 |
| `upf-vm` | 1 / 1 GB / 10 GB | S1 | Open5GS UPF + NAT |
| `cnf-host` | 3 / 4 GB / 30 GB | S2 | Docker Engine + Compose, 11 Open5GS containers + `mongo:8.0` |
| `ausf-vm` | 1 / 1 GB / 10 GB | S1, scaling experiment only | second AUSF; you can skip it unless you run E5 |

Provisioning logs are written to `results/setup-logs/provision-<vm>.log`.

### 3.2 Load the helpers

```bash
source scripts/env.sh
env | grep _IP=          # RAN_IP, DN_IP, CP_IP, UPF_IP, CNF_IP
```

`scripts/env.sh` sets `$REPO` and the VM IP variables, and defines `vm <name> <cmd>`, a shortcut for
`limactl shell <name> -- <cmd>`. **Source it again in every new terminal.**

### 3.3 Subscriber keys

The keys are read at runtime from UERANSIM's default test configuration and are never written to a file:

```bash
export K=$(vm ran-vm yq '.key' /opt/UERANSIM/config/open5gs-ue.yaml)
export OPC=$(vm ran-vm yq '.op'  /opt/UERANSIM/config/open5gs-ue.yaml)
```

> Never commit K/OPc values, kubeconfigs or other credentials (see `AGENTS.md`).

### 3.4 Configure S1 (VNF)

```bash
vm upf-vm sudo UPF_IP=$UPF_IP bash $REPO/vnf/scripts/configure-upf.sh
vm cp-vm  sudo CP_IP=$CP_IP UPF_IP=$UPF_IP bash $REPO/vnf/scripts/configure-cp.sh
vm cp-vm  env K=$K OPC=$OPC bash $REPO/common/scripts/provision-subscribers.sh 1000
```

### 3.5 Configure S2 (CNF, Docker)

```bash
CF=$REPO/cnf/docker/docker-compose.yml
vm cnf-host bash -c "cd $REPO/cnf/docker && sudo docker build -t open5gs:local ."
vm cnf-host sudo bash $REPO/cnf/scripts/render-cnf-configs.sh docker $CNF_IP
vm cnf-host sudo docker compose -f $CF up -d
vm cnf-host sudo docker compose -f $CF cp $REPO/common/scripts/provision-subscribers.sh mongodb:/tmp/p.sh
vm cnf-host sudo docker compose -f $CF exec -T -e K=$K -e OPC=$OPC mongodb bash /tmp/p.sh 1000
```

The generated configs in `cnf/configs/` are git-ignored. To regenerate them, run
`render-cnf-configs.sh` again.

---

## 4. Check that it works (smoke test)

Activate one scenario at a time. `activate` stops the other scenario's VMs, points the gNB at the right
AMF and waits until the core is serving:

```bash
source scripts/env.sh
bash measurements/experiments.sh S1 activate                   # or S2
vm ran-vm bash $REPO/measurements/probe-ready.sh               # seconds until a fresh UE gets a PDU session
UE=$(vm ran-vm bash $REPO/measurements/ue-session.sh up)       # gNB + 1 UE, prints the UE IP
vm ran-vm ping -I uesimtun0 -c 4 $DN_IP                        # traffic through the 5G tunnel
vm ran-vm iperf3 -c $DN_IP -B $UE -t 5
vm ran-vm bash $REPO/measurements/ue-session.sh down
```

If the ping goes through the tunnel, the testbed works.

---

## 5. Run experiments

```bash
bash measurements/experiments.sh S2 activate
bash measurements/experiments.sh S2 E3 3                  # one experiment, 3 repetitions
NLIST="10 100" bash measurements/experiments.sh S2 E3 1   # choose the UE counts
python3 analysis/summarize.py && open results/summary/summary.md
```

| Experiment | Research question | What it measures |
|------------|-------------------|------------------|
| `E1` | RQ2 Lifecycle | core start, VM boot, AMF restart → first UE served |
| `E2` | RQ1 Resources | CPU / memory / disk when idle, with 200 UEs, and at 50 Mbit/s |
| `E3` | RQ3 Control plane | registration and PDU session latency for N UEs at once |
| `E4` | RQ4 User plane | RTT, TCP/UDP throughput, UPF CPU per Mbit/s |
| `E5` | RQ5 Scalability | AUSF scale-out 1 → 2 |
| `E6` / `E6host` | RQ6 Resilience | `kill -9` of AMF/SMF/UPF; power-off of a core VM |
| `E7` | RQ2/RQ7 Operations | AMF config change → service again |

**Full campaign** (both scenarios, ABBA order, ≈ 3.5–4.5 h, keeps the Mac awake). Keep the Mac on power
and close heavy apps first:

```bash
nohup bash measurements/run-all.sh 2 > results/campaign.log 2>&1 &
tail -f results/campaign.log
```

Raw data goes to `results/<experiment>/<scenario>/<timestamp>/`, with a `metadata.json` that records
versions and hardware. **Never hand-edit results.** Regenerate the summary with `analysis/summarize.py`.

---

## 6. Where to look for information

| I want to… | Read |
|------------|------|
| Get a two-minute overview of the project | [`README.md`](README.md) |
| Understand the design: research questions, fairness rules, scenarios S0–S3, interfaces, methodology | [`architecture.md`](architecture.md) |
| Build or operate the testbed, and see where the build deviates from the design and why | [`docs/testbed.md`](docs/testbed.md) |
| See the findings for RQ1–RQ7, threats to validity and campaign notes | [`docs/results.md`](docs/results.md) |
| See all the generated tables | `results/summary/summary.md` (generated by `analysis/summarize.py`) |
| Check scope and comparison criteria | [`docs/README.md`](docs/README.md) |
| Follow repository conventions (commits, terminology, what not to commit) | [`AGENTS.md`](AGENTS.md) |
| Check who is on the team | [`docs/team.md`](docs/team.md) |
| See how a VM was provisioned, or why it failed | `results/setup-logs/provision-<vm>.log` |
| See how a measurement campaign went | `results/campaign.log` |

### Repository map

```
scripts/        Mac-side helpers: env.sh (IPs, `vm` wrapper), create-vms.sh (Lima)
common/         ran-vm / dn-vm provisioning, UERANSIM config, subscriber provisioning
vnf/            S1: VM provisioning + Open5GS configuration
cnf/            S2: cnf-host provisioning, Dockerfile, Compose file, config renderer
measurements/   experiment scripts (experiments.sh, run-all.sh, VM-side helpers)
analysis/       summarize.py: results/ -> results/summary/
results/        raw measurement data, one directory per experiment/scenario/run
```

---

## 7. Everyday commands

| Task | S1 (VNF) | S2 (CNF) |
|------|----------|----------|
| NF status | `vm cp-vm systemctl status 'open5gs-*'` | `vm cnf-host sudo docker compose -f $REPO/cnf/docker/docker-compose.yml ps` |
| AMF logs | `vm cp-vm sudo tail -f /var/log/open5gs/amf.log` | `vm cnf-host sudo docker compose -f $REPO/cnf/docker/docker-compose.yml logs -f amf` |
| Live resources | `vm cp-vm pidstat -u -r -C open5gs 1` | `vm cnf-host sudo docker stats` |
| AMF metrics | `vm cp-vm curl -s $CP_IP:9090/metrics` | `... docker compose ... exec amf curl -s localhost:9090/metrics` |

```bash
limactl list                                   # VM status
limactl stop cp-vm upf-vm                      # turn S1 off
limactl stop cnf-host                          # turn S2 off
limactl start cp-vm                            # IPs stay the same (DHCP lease per MAC)
limactl delete -f ran-vm dn-vm cp-vm upf-vm cnf-host ausf-vm   # remove everything
```

---

## 8. Common problems

| Symptom | Fix |
|---------|-----|
| gNB stuck at "Trying to establish SCTP connection" | The VMs can't reach each other. They must be on `lima:user-v2`: `limactl edit <vm> --set '.networks = [{"lima":"user-v2"}]'`. |
| `$CP_IP` etc. are empty | That VM isn't running, or you're in a new terminal. Start the VM, then run `source scripts/env.sh` again. |
| S2 SMF keeps restarting (freeDiameter "Invalid argument") | Configs must be mounted at `/etc/open5gs/custom`, not over `/etc/open5gs`. |
| S2 core needs ≈14 s after `compose up` | Known NRF readiness race; Open5GS retries registration after ≈10 s. Wait, or add a healthcheck. |
| `git describe` in `ran-vm` reports "dubious ownership" | Use `sudo git -C /opt/UERANSIM describe --tags`. |

More troubleshooting is in [`docs/testbed.md` §9](docs/testbed.md) and [`architecture.md` §14](architecture.md).

---

## 9. Contributing

- Write code, docs and commits in English. Use [Conventional Commits](https://www.conventionalcommits.org):
  `feat:`, `fix:`, `docs:`, `chore:`.
- Keep S1 and S2 comparable: same Open5GS version, same parameters, same test scenarios on both sides.
- Put new docs under `docs/`, one topic per file, and link them from `docs/README.md`.
- Don't push to or rewrite history on `main` without agreeing with the team first.
