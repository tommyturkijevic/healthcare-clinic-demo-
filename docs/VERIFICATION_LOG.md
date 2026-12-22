# VERIFICATION_LOG

_Started 2026-12-22. Runtime: everything in AMP's k3d cluster (Colima profile `agent-manager`), namespace `clinic`. See BUILD_PLAN.md section 0._

| Date | Item | Source checked | Result |
|---|---|---|---|
| 2026-12-22 | AMP install tag | `helm list -A` on amp-local | **Already installed:** chart `wso2-agent-manager-1.0.0` (app v1.0.0), thunderid chart 1.0.0, gateway 1.2.2 (app 1.2.0), OpenChoreo 1.2.0. Reuse it |
| 2026-12-22 | Host RAM | `sysctl hw.memsize` | Dev machine 32 GB; demo machine 24 GB (Tommy). Budget stays 24 GB |
| 2026-12-22 | Tooling | `command -v` | colima, docker, k3d, kubectl, helm, bal, java, git present; **node/npm missing** |
