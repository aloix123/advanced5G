# Documentation

Project: **Network Function Virtualization and Cloud-Native 5G Core Architectures**

Goal: compare virtualized network functions (VNFs) with containerized network functions (CNFs) for the 5G Core.

## Index

- [Team](team.md)
- [Testbed runbook](testbed.md) – build the S1 (VNF) and S2 (CNF/Docker) testbed, run the experiments
- [Results](results.md) – S1 vs S2 performance report for RQ1–RQ7

## Scope

- 5G Core (5GC) control-plane and user-plane functions: AMF, SMF, UPF, NRF, AUSF, UDM, UDR, PCF, NSSF.
- **VNF** deployment: network functions in virtual machines, managed per ETSI NFV architecture (NFVI, VIM, VNFM, NFVO).
- **CNF** deployment: network functions in containers, orchestrated by Kubernetes.

## Comparison criteria

| Area | Metrics |
|------|---------|
| Resources | CPU, memory, disk footprint per NF and idle vs load |
| Lifecycle | Deployment time, startup time, upgrade / rollback effort |
| Scalability | Scale-out time, autoscaling behaviour |
| Performance | UE registration / PDU session setup latency, UPF throughput and latency |
| Resilience | Recovery time after NF failure, availability |
| Operations | Configuration complexity, tooling, observability |

## Planned docs

- Architecture overview (NFV vs cloud-native 5GC)
- Scenario S3 (CNF on Kubernetes/k3s) results
