# VERIFICATION_LOG

_Started 2026-12-22. Runtime: everything in AMP's k3d cluster (Colima profile `agent-manager`), namespace `clinic`. See BUILD_PLAN.md section 0._

| Date | Item | Source checked | Result |
|---|---|---|---|
| 2026-12-22 | AMP install tag | `helm list -A` on amp-local | **Already installed:** chart `wso2-agent-manager-1.0.0` (app v1.0.0), thunderid chart 1.0.0, gateway 1.2.2 (app 1.2.0), OpenChoreo 1.2.0. Reuse it |
| 2026-12-22 | Host RAM | `sysctl hw.memsize` | Dev machine 32 GB; demo machine 24 GB (Tommy). Budget stays 24 GB |
| 2026-12-22 | Tooling | `command -v` | colima, docker, k3d, kubectl, helm, bal, java, git present; **node/npm missing** |
| 2026-12-22 | Tool versions | local CLIs | node v26.15.1 / npm 11.21.3 (brew, just installed); Ballerina 2201.14.1 (Swan Lake Update 14), compatibility with `ballerina/ai` 1.18.0 still `# verify`; OpenJDK 21.0.13; colima 0.10.3; k3d v5.9.0; k3s v1.32.9 |
| 2026-12-22 | OpenRouter key + model | `GET /api/v1/key` → 200; `GET /api/v1/models` | Key valid. Model `openai/gpt-4o-mini` exists and supports `tools` (same model alvkulla verified through AMP) |
| 2026-12-22 | Git remote | `gh repo view` | Private repo `tommyturkijevic/healthcare-clinic-demo-` (trailing dash in the name), pushed `main`. AMP builds the agent from here |
