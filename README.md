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
├── README.md     # this file
└── docs/         # project documentation
    ├── README.md # docs index, scope and comparison criteria
    └── team.md   # team members and roles
```

## Documentation

See [docs/](docs/README.md).

## Team

| Name |
|------|
| Paweł Kupis |
| Paweł Kowalcze |
| Michał Szczepański |

Details in [docs/team.md](docs/team.md).
