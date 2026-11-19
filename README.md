# advanced5G

Compare virtualized network functions (VNFs) with containerized network functions (CNFs).

**Topic:** Network Function Virtualization and Cloud-Native 5G Core Architectures

## Overview

This project studies two ways of deploying 5G Core network functions (AMF, SMF, UPF, NRF, AUSF, UDM, ...):

| Approach | Deployment unit | Orchestration |
|----------|-----------------|---------------|
| **VNF** – Network Function Virtualization | Virtual machine | ETSI NFV MANO (e.g. OpenStack + OSM) |
| **CNF** – Cloud-native | Container / pod | Kubernetes |

Comparison covers resource usage, deployment and scaling time, performance (latency, throughput), resilience and operational complexity.

## Repository layout

```
.
├── README.md          # this file
├── architecture.md    # testbed design: research questions, scenarios, methodology
├── docs/              # project documentation (testbed runbook, results)
├── scripts/           # Mac-side helpers: env.sh (IPs, `vm` wrapper), create-vms.sh (Lima)
├── common/            # ran-vm / dn-vm provisioning, UERANSIM config, subscriber provisioning
├── vnf/               # scenario S1 (VNF): VM provisioning + Open5GS configuration
├── cnf/               # scenario S2 (CNF): cnf-host provisioning, Dockerfile, Compose, config renderer
├── measurements/      # experiment scripts (E1–E7), run-all.sh campaign
├── analysis/          # summarize.py: results/ -> results/summary/summary.md
└── results/           # raw measurement data, one directory per experiment/scenario/run
```

## Documentation

See [docs/](docs/README.md): [testbed runbook](docs/testbed.md) (how to build and run S1/S2) and
[results](docs/results.md) (performance comparison of S1 and S2).

Quick start (macOS, Apple Silicon): `brew install lima jq`, then follow [docs/testbed.md](docs/testbed.md).

## Team

| Name |
|------|
| Paweł Kupis |
| Paweł Kowalcze |
| Michał Szczepański |

Details in [docs/team.md](docs/team.md).
