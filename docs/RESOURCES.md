# RESOURCES

_Started 2026-12-22. Runtime: everything in AMP's k3d cluster (Colima profile `agent-manager`), namespace `clinic`. See BUILD_PLAN.md section 0._

## Baseline 2026-12-22 (before any clinic workload)

- Dev machine: 32 GB. Demo target: **24 GB**. The 24 GB budget applies.
- Colima `agent-manager`: 16 GB / 8 CPU (dev). Rehearsal target: 12 GB.
- `free -m` in the VM: 5194 MiB used / 15958 total (AMP 1.0.0 + OpenChoreo + alvkulla, 4 pods still initialising).
- `kubectl top nodes`: 6222 Mi working set.
- TODO: split AMP vs alvkulla usage (`kubectl top pods -A`) so the clinic budget excludes alvkulla.

## 2026-12-22 15:40, after the first AMP-deployed clinical agent (`kubectl top pods -A`, summed per group)

| Group | Working set |
|---|---|
| AMP + OpenChoreo platform | 4412 Mi |
| alvkulla (other project; excluded from our budget) | 631 Mi |
| clinic (clinical-agent pod only) | 136 Mi |

VM `free -m`: 6698 MiB used of 15958 (buff/cache 7931). The clinic budget so far is ~4.5 GiB (AMP + clinic), well under the 12 GB VM target. HAPI, ThunderID, FHIR MCP and the facade aren't deployed yet.
- 2026-12-22 Phase 1: ThunderID 1.1.2 pod 10–21 Mi (limit 384 Mi). SPA dev server is native (Vite).
- 2026-12-22 Phase 2: HAPI 1.31 Gi with 50 patients loaded (limit 2 Gi, heap 1200m), facade 100 Mi, ThunderID 21 Mi. Clinic total ≈ 1.45 Gi. VM used 8567 / 15958 MiB (all AMP + alvkulla + clinic running).
