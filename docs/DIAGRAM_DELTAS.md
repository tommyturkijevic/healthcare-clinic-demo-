# Diagram deltas

The diagrams in `diagrams/` are unchanged. Where they differ from BUILD_PLAN.md section 0 (22 Dec 2026), section 0 wins.

| Diagram | Shows | Now |
|---|---|---|
| 01, 02 | Separate Colima profiles `amp` (8 GB) and `clinic` (~4 GB) | One profile, `agent-manager` (12 GB). The clinic workloads are in namespace `clinic` in AMP's k3d cluster |
| 01, 02 | ThunderID, the agent and the facade as native macOS processes | Pods in namespace `clinic`. Only the dev SPA (Vite) is native |
| 02 | Open risk: AMP pods reaching host services | Replaced by in-cluster service DNS. Only the browser → cluster path needs verifying |
| 01, 04 | SPA loads the patient list straight from HAPI | The patient list goes through an authenticated path (clinician token checked) |
| 02 | Memory bar: amp 8 + clinic 4 + native 1.5 | VM 12 + native SPA ~0.3 + macOS 5–6 ≈ 18 GB of 24 |
| 03 | Guardrails on the AMP LLM provider; PII masking hides identifiers from the model | Guardrails sit on the **clinical agent's own LLM route** (its model config; console: agent > Configure > clinical-agent-llm-config), not the shared provider. PII masking covers the **clinician's message** only (one JSONPath). FHIR tool results are reduced **in the agent** before the model sees them (`phi_minimize.bal`: no name, identifiers, address, telecom; birth year only), and the agent's loopback relay redacts identifiers in its tool-call history. The agent is stateless per turn and gets the selected patient by FHIR id |
| 03, 04 | Agent writes a draft note to a Ballerina FHIR facade on port 9096 | The draft-note write is `POST /notes` on the existing clinic API (`fhir-facade`, namespace `clinic`, port 8080), reached in-cluster. The clinician token reaches the agent via the clinic API as `X-User-Token`. The API also pins the actor (`act.sub`), because ThunderID 1.1.2 does not cap OBO scopes by the agent's role |
