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
| 2026-12-22 | ThunderID | GitHub releases; `docker manifest inspect` | **v1.1.2** (16 Dec) is the latest stable, a security patch on 1.1.1 (CIBA public-client fix, SD-JWT VC expiry, npm advisories). `ghcr.io/thunder-id/thunderid:1.1.2` is amd64+arm64. **Patch bump: use 1.1.2** (no `v` in tag) |
| 2026-12-22 | AMP tags | GitHub releases | `amp/v1.0.0` (7 Sep) and `amp/v2026.11.0` (29 Oct). Installed: 1.0.0 (2026.11.0 is subscriber-only per public-sector-demo). **Use installed 1.0.0** |
| 2026-12-22 | FHIR MCP server | GitHub releases; GHCR | Release 0.11.0 (29 Oct) confirmed. **Image tags `0.11.0`, `v0.11.0`, `0.11` do NOT exist** on GHCR. `:latest` is amd64+arm64. Plan: use `:latest`, pinned by digest at pull time, and record the digest |
| 2026-12-22 | HAPI FHIR | GitHub releases; Docker Hub manifests | `v8.4.0-2`, `v8.12.0-2` and `v9.0.0-1` (26 Nov, latest starter) are all amd64+arm64. Choice: **`v9.0.0-1`**; fall back to `v8.4.0-2` if it misbehaves |
| 2026-12-22 | Synthea | GitHub releases | Latest tagged release **v4.0.0** (5 Mar 2026), plus a rolling `master-branch-latest`. Use v4.0.0. JDK 21 present |
| 2026-12-22 | Ballerina packages | Central API (`/2.0/registry/packages/...`) | `ballerina/ai` latest **1.19.0** (java25, needs dist 2201.14.0+); 1.16+ are java25-only, and the last java21 build is 1.15.0. `ai.openrouter` 1.0.3 (java21 bala, works on 2201.14). `ballerina/mcp` **1.5.0** (java25; last java21 is 1.3.0). `ballerinax/amp` 1.2.1 (java25; last java21 is 1.1.0). Health packages unchanged from the plan (platform `any`) |
| 2026-12-22 | **AMP Ballerina buildpack vs `ballerina/ai` 1.18** | `kubectl get clusterworkflowtemplate ballerina-buildpack-build`; public-sector-demo | Builder `ghcr.io/openchoreo/buildpack/ballerina:18`, which supports **2201.13.x (Java 21) only**. `ballerina/ai` ≥1.16, `mcp` 1.5.0 and `amp` 1.2.x need **2201.14 (Java 25)**. **CONFLICT.** Resolution proposed: AMP's **`amp-docker`** ClusterWorkflow (builds a Dockerfile from Git, still deployed by AMP). Reported to Tommy |
| 2026-12-22 | Compile spike, 2201.14.1 | `bal build` of a test project | ✅ compiles with ai 1.19.0, mcp 1.5.0, ai.openrouter 1.0.3, amp 1.2.1, health.fhir.r4 6.3.3, international401 4.0.5, clients.fhir 3.0.6. `ai:getPermittedMcpToolConfigs(mcp:StreamableHttpClient|mcpv2:StreamableHttpClient, ...)` exists in ai 1.19.0; `mcp:StreamableHttpClient` is deprecated, so use `ballerina/mcp.v2`. Ballerina 2201.14.2 is available (patch) |
