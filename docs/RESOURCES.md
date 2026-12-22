# RESOURCES

_Started 2026-12-22. Runtime: everything in AMP's k3d cluster (Colima profile `agent-manager`), namespace `clinic`. See BUILD_PLAN.md section 0._

## Baseline 2026-12-22 (before any clinic workload)

- Dev machine: 32 GB. Demo target: **24 GB**. The 24 GB budget applies.
- Colima `agent-manager`: 16 GB / 8 CPU (dev). Rehearsal target: 12 GB.
- `free -m` in the VM: 5194 MiB used / 15958 total (AMP 1.0.0 + OpenChoreo + alvkulla, 4 pods still initialising).
- `kubectl top nodes`: 6222 Mi working set.
- TODO: split AMP vs alvkulla usage (`kubectl top pods -A`) so the clinic budget excludes alvkulla.
