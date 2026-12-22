# Diagram deltas

The diagrams in `diagrams/` are unchanged. Where they differ from BUILD_PLAN.md section 0 (22 Dec 2026), section 0 wins.

| Diagram | Shows | Now |
|---|---|---|
| 01, 02 | Separate Colima profiles `amp` (8 GB) and `clinic` (~4 GB) | One profile, `agent-manager` (12 GB). The clinic workloads are in namespace `clinic` in AMP's k3d cluster |
| 01, 02 | ThunderID, the agent and the facade as native macOS processes | Pods in namespace `clinic`. Only the dev SPA (Vite) is native |
| 02 | Open risk: AMP pods reaching host services | Replaced by in-cluster service DNS. Only the browser → cluster path needs verifying |
| 01, 04 | SPA loads the patient list straight from HAPI | The patient list goes through an authenticated path (clinician token checked) |
| 02 | Memory bar: amp 8 + clinic 4 + native 1.5 | VM 12 + native SPA ~0.3 + macOS 5–6 ≈ 18 GB of 24 |
