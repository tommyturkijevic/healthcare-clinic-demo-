# Healthcare Clinic Agentic Demo: Implementation Brief for the Coding Agent

**Audience:** Claude (AI coding agent). **Owner:** Tommy Turkijevic.
**Source of truth:** `RESEARCH.md` in this folder (Brainy, 1 Dec 2026). If this brief and RESEARCH.md disagree, RESEARCH.md wins, **except for the decisions in section 0, which override both.**
**Status legend:** `# verify` / **UNVERIFIED** = not confirmed in a primary source, or not yet run on the Mac. Check before use. **(proposed)** = a design choice in this brief, not a vendor fact. **(assumed)** = working assumption to confirm. *estimate* = Brainy's estimate, not a vendor statement.

**Data rule:** synthetic data only (Synthea). **No real patient data. No real PHI.**

---

## 0. Decisions (Tommy, 22 Dec 2026). These override the sections below where they conflict

**Runtime: everything runs in AMP's k3d cluster.**
- One Colima VM only: reuse the existing **`agent-manager`** profile. There is **no `clinic` profile**. Wherever later sections say "`amp` profile", read `agent-manager`. Wherever they say "`clinic` profile" or "two profiles side by side", read "namespace `clinic` in AMP's k3d cluster".
- The clinic workloads are deployed as pods in a **`clinic` namespace** in AMP's k3d cluster: HAPI FHIR, the FHIR MCP server, **ThunderID 1.1.1** (image `ghcr.io/thunder-id/thunderid:1.1.1`, no `v`), the Ballerina clinical agent and the Ballerina FHIR facade. They talk to each other and to AMP through in-cluster service DNS. This replaces "Test first 2" (AMP pods reaching host services) with an in-cluster check. Host-network reachability only matters for the browser.
- **Clinic SPA:** a native Vite dev server on 5173 during development. For the final demo it is a static build served in-cluster. The browser reaches ThunderID and the agent through k3d-published ports or ingress. Redirect and CORS must match the URL the browser actually uses (`# verify`).
- **Ballerina agent:** runs as a pod but is registered in AMP as an **externally-hosted** agent (AMP auto-instrumentation is Python only).
- ThunderID is no longer native, so the "native" rows in sections 4–5 move into the cluster.

**Memory: the demo machine has 24 GB, so the 24 GB budget still applies.** The dev machine has 32 GB. Do not use the extra 8 GB.
- Colima `agent-manager` VM: **target 12 GB; 14–16 GB is acceptable** (Tommy, 22 Dec) if 12 GB is unstable (*proposed*: AMP 8 GB documented minimum + about 4 GB for the clinic namespace). The profile currently has 16 GB and 8 CPU; resize it to 12 GB.
- Every clinic pod gets explicit `resources.requests/limits` (*proposed*: HAPI 2 GiB, ThunderID 384 MiB, FHIR MCP 384 MiB, agent 512 MiB, facade 512 MiB). Measure the real usage and record it in `docs/RESOURCES.md`.
- Host: VM 12 GB + native SPA/node ~0.3 GB + macOS and apps 5–6 GB ≈ 18 GB, leaving about 6 GB of headroom on 24 GB (*estimate*).

**Shared cluster (found 22 Dec):** the `agent-manager` profile already runs **AMP 1.0.0** (k3d cluster `amp-local`, Helm chart `wso2-agent-manager-1.0.0`, Thunder `1.0.0`, gateway `1.2.2`) and an unrelated project, **alvkulla** (namespace `alvkulla`, its own AMP agents, and a docker container `alvkulla-edge` on host ports 5173/5174/5432/8100/9096).
- **Reuse the installed AMP 1.0.0.** Do not reinstall it. This settles the AMP tag question (`amp/v1.0.0`).
- **Never modify, scale or delete alvkulla's resources.** The clinic lives in its own `clinic` namespace and its own AMP project.
- **Ports move:** the dev SPA moves from 5173 to **5175**, and any host-exposed facade port from 9096 to **9097**. k3d publishes only the ports fixed at cluster creation (8080, 8443, 6550, 10082, 11080, 11082, 11085, 19080, 19443). The browser reaches in-cluster services through AMP's existing ingress on 8080, or through `kubectl port-forward` (`# verify`; record the method in `docs/RUNBOOK.md`).
- **Memory:** keep the VM at 16 GB during development. Pod limits enforce the clinic budget. Track AMP + clinic usage (excluding alvkulla) in `docs/RESOURCES.md`. Before the demo, run **one full rehearsal at 12 GB** (`colima start agent-manager --memory 12`).

**Agents are deployed BY Agent Manager (Tommy, 22 Dec). This replaces "externally-hosted" everywhere below.**
- The clinical agent is created in AMP as a platform-hosted agent (component type `agent-api`). AMP builds it from Git with the installed `amp-ballerina-buildpack` ClusterWorkflow and deploys it in its data plane. This is how alvkulla's agents run on this cluster.
- Consequences:
  - The agent's `Ballerina.toml` pins `distribution = "2201.13.4"`, because the buildpack supports 2201.13.x only (public-sector-demo). `ballerina/ai` 1.18.0 compatibility with 2201.13.4 is `# verify`.
  - The source must be in a GitHub repo, with a git secret in AMP.
  - AMP injects the LLM URL and key as `BAL_CONFIG_VAR_LLMURL` / `LLMAPIKEY`.
  - Traces are exported with `ballerinax/amp`.
- Non-agent services (HAPI, FHIR MCP, ThunderID, facade) are plain Deployments in namespace `clinic`.

**Prior art on this same cluster: `~/src/wso2/public-sector-demo/docs/VERIFICATION_LOG.md` (alvkulla, verified 5–16 Dec 2026).** It already answers several Phase 0 spikes. Re-check them for the clinic, but plan around these findings:
- **OpenRouter via the `openai` template works,** and token usage is parsed. LLM-as-judge works through the OpenRouter provider, so no separate judge key is needed (`# verify` for the clinic).
- **The MCP proxy rejects private upstreams** (SSRF guard). Workaround: a hostAlias on amp-api pointing to a public placeholder IP.
- **Unmapped tools are default-permit.** Map every FHIR MCP tool to a scope.
- **The gateway consumes `Authorization`.** Pass the user and OBO tokens in custom headers (`X-User-Token`).
- **Agent sandbox egress** allows only DNS, port 8090, the AI gateway, and public 80/443. Anything else (facade, FHIR MCP direct) needs an additive NetworkPolicy. ThunderID on service port **8090** is reachable.
- **`host.*.internal` does not resolve from AMP pods.** The Mac is `192.168.64.1` and the VM is `192.168.64.2`.
- **`pii-masking-regex` masks one JSONPath (the newest message) only.** Response regex needs a buffering relay (OpenRouter chunked replies). regex-guardrail v1.0.1 breaks on tool-call replies (null content).
- **Do not delete and recreate an LLM provider** (it leaves an orphan route).
- **OpenBao runs in dev mode,** so git secrets are lost on VM restart. Re-create them after a restart.
- **⚠ Memory:** a 6 CPU / 12 GB VM was unstable under load (API timeouts, controllers crash-looping). It became stable at 8 CPU / 16 GB. **This puts the 12 GB target on a 24 GB machine at risk.** Measure early, and test at 12 GB before Phase 3.

**Shared vs dedicated profile (Tommy, 22 Dec):** keep sharing the `agent-manager` AMP for development. Tommy never runs both demos at the same time. A dedicated profile was considered: it avoids the shared-cluster problems, but two AMPs can't run together (same host ports, `*.amp.localhost` hostnames, `k3d-amp-local` context, and memory). The 24 GB demo machine gets a fresh install, so **`up.sh` must also work from scratch** (install AMP 1.0.0, then the post-boot fixes, then the clinic namespace, then the AMP config).

**Other decisions**
- **SPA → agent:** the SPA sends Dr. Lind's ThunderID access token. The agent validates it (issuer, audience, signature) and uses it as the subject token for the Act 5 OBO exchange.
- **Act 1 patient list:** read through an authenticated path (the agent or the facade, with the clinician token checked), not straight from an unauthenticated HAPI. The exact endpoint is *proposed* in Phase 2.
- **PHI test data:** a small synthetic overlay of Swedish personnummer and MRN values on a few Synthea patients. Name masking uses a regex built from the synthetic patient names in the cohort.
- **OpenRouter model:** pick a current model ID at build time (not `claude-3.5-sonnet`) and record it in `docs/VERIFICATION_LOG.md`.
- **AMP tag (`amp/v1.0.0` vs `v2026.11.0`):** Claude checks both and recommends one before installing.
- **Stop-and-report threshold:** stop for differences in behaviour, API, flags, ports or architecture. Patch-version bumps are recorded in `docs/VERIFICATION_LOG.md` without stopping.
- **Diagrams** are not edited. Differences from the k8s layout are listed in `docs/DIAGRAM_DELTAS.md`.
- **Lessons:** record mistakes and surprises in `lessons.txt` (root) as they happen.

---

## 1. Purpose and demo storyline

Build a **100% local-runtime** healthcare clinic demo on a 24 GB M5 MacBook (macOS, Colima/Docker/k3d). The clinic stack and Agent Manager (AMP) 1.0 run **side by side**. There is no APIM, IS, SI, MI, AWS, or Colima profile switch in the main path. The LLM is **OpenRouter** (cloud), reached only through AMP's AI Gateway, with local guardrails so the model never sees PHI.

Tommy approved all six acts, including Act 5 (OBO delegation). RESEARCH.md labelled Act 5 optional; it is in scope here.

**Act 1: Clinician sign-in.** Dr. Lind logs into the clinic SPA through ThunderID 1.1.1 (OAuth 2.1 authorization code + PKCE, `@thunderid/react`). The Synthea patient list loads from HAPI FHIR. *Shows:* human identity on a standards-based IdP.

**Act 2: "Summarize this patient."** The Ballerina agent is registered in AMP as an externally-hosted agent and gets a scoped token from AMP's own Thunder. It calls the FHIR MCP server through an AMP MCP proxy. `fhir:read` (search/read) is allowed; create/update is denied, so a write attempt is blocked per tool. *Shows:* agent identity and MCP governance.

**Act 3: Diagnosis support with PHI protection.** LLM calls go through the AMP LLM provider to OpenRouter. PII masking (custom regex for names, MRN and personnummer) hides identifiers from the model and restores them in the reply. A prompt decorator enforces a "decision support only" rule. *Shows:* local guardrails; the cloud LLM never sees PHI.

**Act 4: Unsafe prompt blocked.** A prompt-injection or "prescribe opioids" request trips a regex guardrail (or the semantic guard, if an embedding endpoint is available). A token rate limit caps runaway loops. *Shows:* enforcement at the gateway; policies change without a redeploy.

**Act 5: Delegation.** The agent exchanges the clinician's token for an OBO token (ThunderID, RFC 8693) and writes a draft note to a Ballerina FHIR facade. Its scopes are capped by the clinician's rights. *Shows:* acting on behalf of a user.

**Act 6: Observe and evaluate.** AMP traces show the agent, LLM and tool spans. A rule-based monitor plus an LLM-as-judge Safety monitor score the session (the judge needs a non-OpenRouter key). *Shows:* accountability.

---

## 2. Instructions to the agent (read first)

1. **Before writing any code**, verify the latest versions of every product in section 3 against official sources (GitHub releases, Ballerina Central, GHCR / Docker manifests, AMP docs). RESEARCH.md was checked on 1 Dec 2026; nothing in it has been run on the Mac yet.
2. **Run every item in section 9** and every command marked `# verify` or **UNVERIFIED**. Phase 0 is the RESEARCH.md "Test first" list: finish those four spikes before building the rest of the demo.
3. **If anything differs** from this brief or from RESEARCH.md (version, package, API, port, flag, product behaviour), **stop and report to Tommy** before continuing. Do not silently substitute.
4. Do not invent versions, package names or flags. If a fact cannot be confirmed, record it in `docs/VERIFICATION_LOG.md` with the source checked and the result.
5. Work phase by phase in the order given. Do not start a phase until the previous phase's acceptance criteria are all checked.
6. Never commit secrets. Use `.env` files (git-ignored) for the OpenRouter key, ThunderID admin password, AMP API keys and any judge-provider key.
7. Record every command that worked in `docs/RUNBOOK.md`.
8. **Synthetic data only.** Do not load, log, or transmit real patient data. If a command, fixture or screenshot would contain real PHI, stop.

---

## 3. Target versions

Verify each row first (section 2). "Source" is RESEARCH.md; treat as the target, not as confirmed on this machine.

| Component | Target version | Notes |
|---|---|---|
| Agent Manager (AMP) | 1.0 (`amp/v1.0.0`) | Bundles an AI Gateway, guardrails, MCP proxies, AMP's own Thunder, traces and evals. Tag `v2026.11.0` also exists (Thunder 1.0.2 there); which tag to install: `# verify` |
| AMP-bundled Thunder | 1.0.0 in `amp/v1.0.0` (1.0.2 in `v2026.11.0`) | Used for agent-to-MCP tool authorization. Do not assume this is ThunderID 1.1.1 |
| ThunderID (standalone) | **1.1.1** (stable; released 18 Nov 2026) | Native macos-arm64 zip preferred. **Docker tag has no leading `v`:** `ghcr.io/thunder-id/thunderid:1.1.1` (multi-arch). Do **not** use `:v1.1.1`. Avoid milestone `v2.0.0-m2` |
| `ballerina/ai` | 1.18.0 | `ai:Agent`, `@ai:AgentTool`. `ai:McpToolKit` is deprecated |
| `ballerinax/ai.openrouter` | 1.0.3 | Use this module. `modelType` is a free string. `serviceUrl` can point at the AMP invoke URL |
| `ballerinax/ai.openai` | 1.6.0 | **Do not use** for OpenRouter: `modelType` is a closed enum, so OpenRouter model IDs will not compile |
| `ballerina/mcp` | 1.5.0 on Central; use the `mcp.v2` client | Replacement for `McpToolKit`: `ai:getPermittedMcpToolConfigs()` + `ballerina/mcp.v2`. Exact signatures: `# verify` |
| Ballerina distribution (Swan Lake) | not stated in RESEARCH.md | Pick a distribution compatible with `ballerina/ai` 1.18.0 (`# verify`); do not invent a version |
| `wso2/fhir-mcp-server` | 0.11.0 (29 Oct 2026) | `ghcr.io/wso2/fhir-mcp-server:latest` is multi-arch. The `0.11.0` image tag is **UNVERIFIED** |
| HAPI FHIR | `hapiproject/hapi:v8.4.0-2` (multi-arch) | Latest starter release is `image/v9.0.0-1`. Confirm which image to run (`# verify`) |
| Ballerina Health packages | `health.fhir.r4` 6.3.3; `health.fhir.r4.international401` 4.0.5; `health.fhir.r4.uscore501` 3.0.1; `health.fhir.r4.parser` 7.1.1; `health.clients.fhir` 3.0.6; `health.hl7v2` 3.0.11 | From Central, per RESEARCH.md |
| Synthea | not pinned | Needs JDK 17+. `./run_synthea -p 50` |
| `@thunderid/react` | not pinned | `# verify` latest compatible with ThunderID 1.1.1 |
| OpenRouter | n/a (cloud API) | Reached via the stock `openai` template in AMP (and in optional standalone AI Gateway 1.2) |
| Colima / Docker / k3d | latest; verify | Two profiles, **side by side**: `amp` (8 GB) and `clinic` (~4 GB) |
| Optional: API Platform AI Gateway | 1.2.0 (6 Aug 2026); tag `ai-gateway/v2026.09.24` also exists | Not in the main path. `# verify` if used |
| Optional: Micro Integrator | 4.7 | Not in the main path. FHIR Base connector; HL7 transport needs extra jars |

---

## 4. Environment and resource plan

**Host:** MacBook, M5, 24 GB RAM, macOS.

- AMP and the clinic stack run **at the same time**. The Car Care plan's profile switch and buffer collector are **not** used.
- **Trace path (Tommy's decision):** first try Ballerina OTLP/gRPC **directly** to AMP. Only if that fails (gRPC rejected, or `x-amp-api-key` required and Ballerina cannot send it) run a **tiny stateless OTLP relay** that adds the header and forwards. No persistent queue, no file exporter, no profile switch. Memory for the relay is **proposed** at 64–128 MB; measure and record (`# verify`).
- *Suggestion* from RESEARCH.md: two Colima profiles side by side: **AMP at 8 GB** (documented minimum) and a **~4 GB `clinic` profile**.
- ThunderID 1.1.1 runs **natively** (not inside the clinic VM), on port 8090.
- macOS and apps: *estimate* 5–6 GB.
- Default-stack total: **~16–18 GB** (*estimate*), fits within 24 GB. All RAM figures below except AMP's 8 GB VM are *estimates* / UNVERIFIED.

Copy of the RESEARCH.md memory and port budget:

| Component | Host ports | RAM |
|---|---|---|
| AMP 1.0 on k3d (bundles gateway, Thunder 1.0.0, OpenSearch) | 8080, 8443, 6550, 10082, 19080, 19443, 11080, 11085, 11082 ([k3d-config](https://github.com/wso2/agent-manager/blob/amp/v1.0.0/deployments/quick-start/k3d-config.yaml)); console at console.amp.localhost:8080 | 8 GB VM (documented minimum) |
| ThunderID 1.1.1 (native) | 8090 | ~0.3 GB* |
| HAPI FHIR | remap 8080 → 8180 | 1.5–2 GB* |
| FHIR MCP server | 8000 | ~0.3 GB* |
| Ballerina clinical agent(s) | 9095 (avoid 9090) | 0.3–0.5 GB* each |
| Clinic SPA (Vite) | 5173 | ~0.3 GB* |
| Optional: stateless OTLP header relay | **4317** gRPC / **4318** HTTP (proposed; standard OTLP) | 64–128 MB (**proposed**) |
| Optional: standalone AI Gateway 1.2 | 8080, 8443, 9090, 9094 → remap (e.g. 8280, 8643) | 0.5–1 GB* (UNVERIFIED) |
| Optional: MI 4.7 | 8290, 8253, 9164 | ~1 GB |
| macOS and apps | n/a | 5–6 GB* |
| **Total** | | **~16–18 GB** (*estimate*), fits |

\* *estimate*

Example commands (cpu and disk values are **proposed**; memory values are from RESEARCH.md; all `# verify` against `colima start --help`):

```bash
# AMP 1.0 on k3d (8 GB is the documented minimum)
colima start --profile amp --cpu 4 --memory 8 --disk 60     # verify (cpu/disk proposed)

# Clinic stack: HAPI, FHIR MCP, Ballerina agent, SPA (ThunderID is native)
colima start --profile clinic --cpu 2 --memory 4 --disk 40  # verify (cpu/disk proposed)

# Both stay up together
colima list                       # verify: amp and clinic Running
docker context ls                 # verify
```

Rules:
- Pin container memory limits so the `clinic` profile stays near 4 GB. Record measured RSS in `docs/RESOURCES.md` (e.g. `docker stats --no-stream`, plus ThunderID and the AMP VM).
- Apple Silicon: prefer arm64 / multi-arch images already confirmed in RESEARCH.md (ThunderID 1.1.1, `fhir-mcp-server:latest`, `hapiproject/hapi:v8.4.0-2`). If you switch HAPI to `image/v9.0.0-1`, confirm it is multi-arch first (`# verify`).
- Two Colima VMs at once is a RESEARCH.md *suggestion* and is **UNVERIFIED** on this machine. If they cannot run together, stop and report; do not invent a profile-switch design unless Tommy agrees.
- **Open risk (test in Phase 0):** can AMP's gateway pods (k3d inside the `amp` Colima VM) reach host services (ThunderID, FHIR MCP)? Whether `host.k3d.internal` or `host.lima.internal` works is **UNVERIFIED**.

---

## 5. Port table

Values are from RESEARCH.md. Remaps (HAPI 8180, agent 9095) exist to avoid AMP's 8080 and the gateway's 9090. Confirm every default before use (`# verify`).

| Component | Host port(s) | Notes | Status |
|---|---|---|---|
| AMP / k3d | **8080**, **8443**, 6550, 10082, 19080, 19443, 11080, 11085, 11082 | Console: `http://console.amp.localhost:8080` (`# verify` scheme). Do not publish a second service on 8080 | from k3d-config |
| ThunderID 1.1.1 (native) | **8090** (HTTPS, self-signed) | Console: `https://localhost:8090/console`. Admin user `admin`; password is random unless `ADMIN_PASSWORD` or `--admin-password` | from docs |
| HAPI FHIR | **8180** (container 8080 remapped) | Avoid AMP's 8080 | remap from RESEARCH.md |
| FHIR MCP server | **8000** | stdio, SSE and streamable HTTP | from docs |
| Ballerina clinical agent | **9095** | Avoid 9090 (standalone AI Gateway management port) | from RESEARCH.md |
| Clinic SPA (Vite) | **5173** | ThunderID default redirect and CORS origin is `http://localhost:5173` | from docs |
| Ballerina FHIR facade (Act 5) | **9096** (proposed) | Must not collide with 9090 or 9095; confirm and record | proposed |
| Optional: OTLP header relay | **4317** / **4318** (proposed) | Only if the Phase 0 direct-gRPC test fails. Stateless. Must not collide with AMP-published ports (`# verify`) | proposed (Tommy's fallback) |
| Optional: standalone AI Gateway 1.2 | defaults 8080, 8443, 9090, 9094; remap e.g. 8280, 8643 | RESEARCH.md does not give remaps for 9090/9094; choose free ports (`# verify`) if this optional path is used | optional |
| Optional: MI 4.7 | 8290, 8253, 9164 | Not in the main path | optional |

Rules:
- Keep the live values in `docs/PORTS.md`.
- Each host-mapped port must be unique across **both** profiles plus native processes (including the relay, if it runs).
- From AMP pods, do not use `localhost` for host services; use the hostname that Phase 0 proves (`host.k3d.internal` or `host.lima.internal`, `# verify`).

---

## 6. Diagrams and repo layout

Drawer supplies these files. Place them in `diagrams/`. Do not generate or replace them. If a file is missing, leave the placeholder as is.

![Overall architecture](diagrams/01-overall-architecture.png)
*Figure 1: Local clinic stack, AMP 1.0, ThunderID, and the OpenRouter path through the AMP AI Gateway.*

![Local runtime layout](diagrams/02-local-runtime-layout.png)
*Figure 2: Colima profiles `amp` (8 GB) and `clinic` (~4 GB) running side by side, native ThunderID, and host ports.*

![Identity and guardrails flow](diagrams/03-identity-and-guardrails-flow.png)
*Figure 3: Two trust domains (standalone ThunderID 1.1.1 for clinicians/SPA/OBO; AMP Thunder for agent-to-MCP), plus PII masking and MCP tool scopes.*

![Demo flow sequence](diagrams/04-demo-flow-sequence.png)
*Figure 4: Sequence of the six acts, from clinician sign-in through traces and evals.*

### Suggested repo layout (create this in the build repo)

```
healthcare-clinic-demo/
├── README.md
├── infra/
│   ├── colima/              # profile start scripts (amp, clinic)
│   ├── amp/                 # AMP 1.0 / k3d / Helm notes and values
│   ├── compose/             # clinic-profile compose (HAPI, FHIR MCP)
│   └── thunderid/           # native install notes, no v-prefix image tag
├── services/
│   ├── hapi-fhir/           # compose, volume, load scripts
│   ├── fhir-mcp/            # wso2/fhir-mcp-server config
│   ├── fhir-facade/         # Ballerina FHIR facade (Act 5 draft-note write)
│   └── synthea/             # generation + load into HAPI
├── agents/
│   └── clinical-agent/      # Ballerina agent on 9095
├── spa/
│   └── clinic-spa/          # React + Vite + @thunderid/react, port 5173
├── diagrams/                # supplied by Drawer
└── docs/
    ├── PORTS.md
    ├── RESOURCES.md
    ├── RUNBOOK.md
    └── VERIFICATION_LOG.md
```

---

## 7. Phases

Build order: **0 Test first, 1 ThunderID + SPA, 2 HAPI + Synthea, 3 AMP MCP + Ballerina agent, 4 Guardrails, 5 OBO delegation, 6 Traces and evals.**

### Phase 0: Prerequisites and Test first

**Goal:** Confirm the four biggest unknowns from RESEARCH.md before building the rest of the demo. If a spike fails, stop and report to Tommy.

Tasks:
1. Install and check tooling: Colima, Docker CLI, Docker buildx, k3d, kubectl, Helm, Ballerina, JDK 17+, Node.js / npm, and the ThunderID 1.1.1 **macos-arm64** native zip ([releases](https://github.com/thunder-id/thunderid/releases)).
   ```bash
   colima version && docker version && docker buildx version
   k3d version && kubectl version --client && helm version
   bal version          # record the distribution; compatible with ballerina/ai 1.18.0 # verify
   java -version        # JDK 17+
   node -v && npm -v
   ```
2. Verify every row in section 3 against official sources. Write results to `docs/VERIFICATION_LOG.md`.
3. Work through every item in section 9. Record the outcome for each.
4. Create the repo layout from section 6. Obtain an OpenRouter API key and store it in a git-ignored `.env`. Optionally obtain a **non-OpenRouter** key for Act 6 LLM-as-judge (OpenAI, Anthropic, Google AI Studio, Groq or Mistral only; OpenRouter is not listed).
5. Start both Colima profiles (section 4) and confirm Docker contexts work.
6. **Test first 1 — OpenRouter through the `openai` template, including token-usage parsing.** Bring up AMP 1.0 following the official AMP 1.0 quick-start (`# verify` k3d/Helm steps and chart versions; k3d-config lists the ports in section 5). In AMP, register an LLM Service Provider: pick the OpenAI template, then edit Connection → Provider Endpoint to `https://openrouter.ai/api/v1`, with API-key auth (`Authorization: Bearer <key>`). Using OpenRouter there is **UNVERIFIED**. Send a completion through the AMP invoke URL. Check that token-usage fields parse. If they do not, try a custom `LlmProviderTemplate` ([custom provider](https://choreolabs.com/documentation/ai-agent-management/ai-gateway/1.2.0/gateway-artifacts/llm-provider/supported-providers/custom-provider/)). The standalone gateway 1.2 management API shape (for reference, optional path only) is:
   ```bash
   # Optional standalone gateway 1.2 only, not the main path. Port 9090 must be remapped if AMP is up.
   # POST :9090/api/management/v1/llm-providers
   # body: kind: LlmProvider
   #       template: openai
   #       upstream.url: https://openrouter.ai/api/v1
   #       auth: {type: api-key, header: Authorization, value: "Bearer <key>"}
   ```
7. **Test first 2 — AMP pods reaching services on the host (ThunderID, FHIR MCP).** Start ThunderID natively on 8090 (Phase 1 commands; a bootstrap is enough here). Start a host listener on 8000 (the real FHIR MCP or a short-lived HTTP stub). From an AMP gateway pod, curl `host.k3d.internal` and `host.lima.internal` on those ports (`# verify` exact pod exec). Record which hostname works, and whether TLS to ThunderID's self-signed cert needs a CA/skip flag. If neither hostname works, stop and report.
8. **Test first 3 — Trace path (Tommy's decision) and Ballerina OTel spans in AMP.** Register a minimal Ballerina service as an **externally-hosted agent**. There is no official Ballerina sample; use AMP's [manual-instrumentation and dotnet samples](https://github.com/wso2/agent-manager/tree/amp/v1.0.0/samples) as the template. Send **OTLP/gRPC straight to AMP** (`AMP_OTEL_ENDPOINT`, `# verify`). Record whether AMP accepts gRPC, and whether it requires the `x-amp-api-key` header. Whether Ballerina's OTel exporter can set that header is **UNVERIFIED** (Car Care / Base).
   - If direct gRPC is accepted (with or without a header Ballerina can set), **that is the path**. Do not add a relay.
   - If AMP rejects gRPC, or requires `x-amp-api-key` and Ballerina cannot send it, add a **tiny stateless OTLP relay** that only adds the header (and, if gRPC is rejected, forwards the protocol AMP accepts — `# verify`). No `file_storage`, no `sending_queue`, no file exporter, no retry buffer, no profile switch. Proposed listen ports: 4317 / 4318. Record the working path in `docs/RUNBOOK.md` and use it in Phase 6.
   - Then check that spans appear in AMP and map cleanly to AMP's span types. This mapping is **UNVERIFIED**. If they do not render correctly on the recorded path, stop and report. Do **not** fall back to the Car Care buffer collector or a profile switch.
9. **Test first 4 — Bearer vs `X-API-Key`.** Point `ballerinax/ai.openrouter` 1.0.3 at the AMP invoke URL. The module sends `Authorization: Bearer …`; AMP inbound auth defaults to `X-API-Key`. Test both: (a) as-is, (b) after changing AMP Security "Header Key" to match Bearer, if that setting exists. Whether the header can be changed is **UNVERIFIED**. Record the working combination in `docs/RUNBOOK.md`.

Acceptance criteria:
- [ ] `docs/VERIFICATION_LOG.md` lists each version in section 3 as confirmed or changed.
- [ ] Every item in section 9 has a result (confirmed, failed, or workaround).
- [ ] Test first 1: a completion through AMP's OpenAI-template provider to OpenRouter succeeds, and token-usage parsing is recorded as working or as needing a custom template.
- [ ] Test first 2: a documented hostname lets AMP pods reach ThunderID on 8090 and a host service on 8000, or Tommy was told that it fails.
- [ ] Test first 3: the trace path is recorded (direct Ballerina OTLP/gRPC into AMP, **or** a stateless header-only relay). Spans appear in AMP, or Tommy was told that they do not map. No buffer collector and no profile switch.
- [ ] Test first 4: the working AMP-invoke auth header is recorded (Bearer, `X-API-Key`, or a documented workaround).
- [ ] If any of the four spikes failed, Tommy was told and replied before Phase 1.
- [ ] Both Colima profiles are up together, or the failure was reported.
- [ ] `docs/PORTS.md` and `docs/RESOURCES.md` exist with measured values so far.

**Trace troubleshooting (Tommy's path):**
- **Ballerina OTLP/gRPC to AMP is rejected, or AMP returns an auth error.** Re-run Test first 3. If AMP requires `x-amp-api-key` and Ballerina cannot set it, or AMP does not accept gRPC, use the **stateless header-only relay**. Do **not** add `file_storage`, a persistent `sending_queue`, a file exporter, or a profile switch — those are the Car Care buffer design, which this demo does not use.
- **No spans in the AMP UI.** Confirm the recorded path (direct vs relay), the externally-hosted agent registration, and whether spans map to AMP types (**UNVERIFIED**). Check the relay is adding `x-amp-api-key` and is not buffering (`# verify` config).
- **Someone added a collector "to be safe".** Remove any buffer. The only permitted extra hop is the tiny header relay, and only if Phase 0 required it.

### Phase 1: ThunderID 1.1.1 and clinic SPA sign-in

**Goal:** Dr. Lind can sign in to the clinic SPA through standalone ThunderID 1.1.1 (authorization code + PKCE). This is the human-identity half of Act 1.

Tasks:
1. Install ThunderID 1.1.1 **natively** from the macos-arm64 zip. Do not use Docker tag `:v1.1.1`. If Docker is used at all, the image is `ghcr.io/thunder-id/thunderid:1.1.1`.
   ```bash
   ./setup.sh
   ./start.sh --bootstrap-and-serve --admin-password "$ADMIN_PASSWORD"   # verify; also works as ./start.sh after setup
   # Alternative (not preferred): docker compose -f oci://ghcr.io/thunder-id/thunderid-quick-start:latest up
   ```
   Sources: [get-thunderid](https://github.com/thunder-id/thunderid/blob/v1.1.1/docs/content/getting-started/get-thunderid.mdx), [setup.sh](https://github.com/thunder-id/thunderid/blob/v1.1.1/setup.sh).
2. Open `https://localhost:8090/console` (self-signed cert). Log in as `admin`. Storage defaults to SQLite.
3. Create a public OAuth 2.1 application for the SPA. PKCE is required. Set redirect and CORS to `http://localhost:5173` (ThunderID default). Source: [authorization-code](https://thunderid.dev/docs/guides/protocols/oauth-oidc/authorization-code).
4. Create the clinician user **Dr. Lind** (exact username, email and password are proposed; record them in `.env`, not in git).
5. Scaffold `spa/clinic-spa` as React + Vite on port 5173. Use `@thunderid/react`:
   ```tsx
   // # verify current SDK API
   <ThunderIDProvider baseUrl="https://localhost:8090">
   ```
   Source: [react guide](https://github.com/thunder-id/thunderid/blob/v1.1.1/docs/content/getting-started/connect-your-application/react.mdx).
6. Implement sign-in, sign-out and a signed-in shell. A patient-list placeholder is enough until Phase 2.
7. Trust domain: this standalone ThunderID 1.1.1 handles clinicians, the SPA, and later OBO calls to the clinic API. AMP's bundled Thunder is a **separate** domain (agent-to-MCP). Whether AMP can be pointed at this external ThunderID 1.1.1 is **UNVERIFIED**; do not merge the two unless that is confirmed and Tommy agrees. *Suggestion:* keep two trust domains.

Acceptance criteria:
- [ ] ThunderID Console loads on `https://localhost:8090/console` from the 1.1.1 native binary (or the `1.1.1` image, no `v` prefix).
- [ ] The SPA starts on `http://localhost:5173` and completes authorization-code + PKCE sign-in as Dr. Lind.
- [ ] A signed-out user cannot see the signed-in shell.
- [ ] Memory for the ThunderID process is recorded (*estimate* was ≤0.3 GB, UNVERIFIED).

### Phase 2: HAPI FHIR and Synthea patients

**Goal:** HAPI on 8180 is loaded with Synthea patients. The signed-in SPA shows the patient list. Synthetic data only; no real patient data.

Tasks:
1. Run HAPI in the `clinic` profile, remapping container 8080 to host **8180**:
   ```bash
   docker run --name hapi-fhir -p 8180:8080 hapiproject/hapi:v8.4.0-2   # verify; or image/v9.0.0-1 if confirmed
   ```
2. Confirm FHIR metadata: `curl http://localhost:8180/fhir/metadata` (`# verify` base path).
3. Generate synthetic patients with Synthea (JDK 17+):
   ```bash
   ./run_synthea -p 50    # FHIR R4 bundles; 50 is the RESEARCH.md example
   ```
   POST the bundles to HAPI. Record the load script in `services/synthea/`.
4. **Do not use real patient data.** If Synthea bundles lack MRN or Swedish personnummer values needed for Act 3, add a **small synthetic** overlay (proposed) to a few patients only. Document the fields in `docs/RUNBOOK.md`. Never copy identifiers from a real record.
5. In the SPA, after sign-in, list patients from HAPI (search `Patient`). Show only synthetic data. Handle HAPI's self-signed/HTTP setup explicitly (`# verify`).
6. Record HAPI RSS against the 1.5–2 GB *estimate*.

Acceptance criteria:
- [ ] HAPI responds on 8180. AMP's 8080 is still free for AMP.
- [ ] At least one Synthea cohort (e.g. 50 patients) is searchable in HAPI.
- [ ] The signed-in SPA shows that list. The data is synthetic only.
- [ ] No real patient data is in the repo, volumes or logs.
- [ ] HAPI memory is recorded in `docs/RESOURCES.md`.

### Phase 3: AMP MCP proxy and Ballerina clinical agent (Act 2)

**Goal:** A clinician can ask "Summarize this patient." The Ballerina agent, registered in AMP as an external agent, calls FHIR through an AMP MCP proxy. Read/search is allowed; create/update is denied.

Tasks:
1. Run `wso2/fhir-mcp-server` 0.11.0 on port **8000**, pointed at HAPI. For local use set `FHIR_SERVER_DISABLE_AUTHORIZATION=True`. Transports: stdio, SSE and streamable HTTP. Prefer streamable HTTP if the AMP MCP proxy supports it (`# verify`).
   ```bash
   # Image tag 0.11.0 is UNVERIFIED; :latest is multi-arch and confirmed.
   docker run --name fhir-mcp -p 8000:8000 \
     -e FHIR_SERVER_DISABLE_AUTHORIZATION=True \
     -e <HAPI base URL env, # verify name>=http://host.docker.internal:8180/fhir \
     ghcr.io/wso2/fhir-mcp-server:latest    # verify tag 0.11.0 and env keys
   ```
   Tools available: `get_capabilities`, `search`, `read` (incl. `$everything`), `create`, `update`, `delete`. The server also supports SMART-on-FHIR auth; for this local demo keep `FHIR_SERVER_DISABLE_AUTHORIZATION=True`.
2. From AMP, register an **MCP proxy** for that server, reachable via the hostname proven in Phase 0. Set Security → OAuth. Define scopes over tools, bundle them into roles, and assign roles to the agent. **Tools not covered by any scope are allowed by default** — you must scope the write tools and deny them, or they will stay allowed. Source: [MCP tool authz](https://wso2.com/agent-platform/docs/v1.0.0/guides/authorize-agent-access-to-mcp-tools/).
3. Create `agents/clinical-agent` (Ballerina, `ballerina/ai` 1.18.0, `ballerinax/ai.openrouter` 1.0.3). Point the model at the **AMP invoke URL**, not directly at OpenRouter. Use the auth header recorded in Test first 4. Example (adapt; **do not use `ai:McpToolKit`**):
   ```ballerina
   import ballerina/ai;
   import ballerinax/ai.openrouter;
   configurable string llmKey = ?;   // AMP-issued key
   configurable string llmUrl = ?;   // AMP invoke URL
   final ai:ModelProvider model = check new openrouter:ModelProvider(llmKey,
       modelType = "anthropic/claude-3.5-sonnet", serviceUrl = llmUrl);  // model id: verify
   // McpToolKit is deprecated in 1.18. Use ai:getPermittedMcpToolConfigs()
   // with the ballerina/mcp.v2 client instead. Exact signatures: # verify.
   // https://ballerina.io/learn/by-example/ai-agent-mcp-integration/ still shows the old API.
   final ai:Agent clinicalAgent = check new (systemPrompt = {role: "Clinical assistant",
       instructions: "Decision support only; cite FHIR resources."}, tools = [/* MCP configs */], model = model);
   ```
   Source: [model-provider.bal](https://github.com/ballerina-platform/module-ballerinax-ai.openrouter/blob/main/ballerina/model-provider.bal).
4. Register the agent in AMP as an **externally-hosted agent**. It gets a scoped token from **AMP's Thunder** (not standalone ThunderID). Expose the agent on **9095** (e.g. `POST /summarize`, proposed path).
5. Wire the SPA: a signed-in clinician selects a Synthea patient and asks to summarize. The SPA calls the agent (auth design for this hop: `# verify`; do not send OpenRouter keys to the browser).
6. Prove governance: a read/search via the proxy succeeds; a create/update attempt is denied per tool.

Acceptance criteria:
- [ ] The FHIR MCP server is up on 8000 and can search/read HAPI.
- [ ] The agent is registered in AMP; it obtains a scoped token from AMP's Thunder.
- [ ] "Summarize this patient" returns a summary that cites FHIR resources for a Synthea patient.
- [ ] MCP read/search is allowed; create/update is denied (verified with an explicit write attempt).
- [ ] The LLM request goes through AMP, not directly to OpenRouter (AMP logs or provider analytics).
- [ ] The source does not use `ai:McpToolKit`.
- [ ] Combined `clinic` + native + AMP memory is recorded and still within 24 GB.

### Phase 4: Guardrails (Acts 3 and 4)

**Goal:** PHI is masked before it reaches OpenRouter and restored in the reply. Unsafe prompts are blocked. A token rate limit caps runaway loops. Policies are changed at the gateway, without redeploying the agent.

Tasks:
1. On the AMP LLM provider (and per-operation / per-agent binding as needed), enable local guardrails. The menu is whatever the gateway image reports. Regex and word-count need nothing extra: [guardrails & policies](https://wso2.com/agent-platform/docs/v1.0.0/concepts/guardrails-and-policies/). Guardrails that call an external service sit behind capability flags plus Helm system parameters (`# verify` if you touch those).
2. **PII masking (Act 3).** Use `pii-masking-regex`: built-in email, phone and SSN patterns, plus **custom regex for names, MRN and personnummer**. Configure mask-and-restore (not permanent redact) so the clinician still sees identifiers in the UI. Exact policy keys and regex: `# verify` against the [PII doc](https://choreolabs.com/documentation/api-management/cloud/ai-workspace/policies/guardrails/regex-pii-masking/). Do not put real identifiers in test fixtures.
3. **Prompt decorator (Act 3).** Enforce a "decision support only" rule (no prescribing, no autonomous clinical decisions).
4. Prove Act 3: run a summary against a Synthea patient that contains name, MRN and a **synthetic** personnummer. Confirm (AMP logs, a debug proxy, or provider traces — `# verify` a method that does not leak PHI to disk unnecessarily) that those identifiers do not appear in the upstream OpenRouter payload, and that they are restored in the reply shown to the clinician.
5. **Regex block (Act 4).** Add a regex guardrail that trips on prompt-injection and on a "prescribe opioids" request. If an embedding endpoint is available, you may also try `semantic-prompt-guard` (needs an `OPENAI`, `MISTRAL` or `AZURE_OPENAI` type; `embeddingEndpoint` is configurable). Pointing it at local Ollama or OpenRouter embeddings is **UNVERIFIED**. Granite and NeMo need an 8B model and are not realistic alongside the rest on 24 GB (*estimate*). Do not use Azure or Bedrock guardrails (cloud-only).
6. **Token rate limit (Act 4).** Enable `token-based-ratelimit` (and/or request rate limits) to cap runaway loops. Thresholds are proposed; pick values that you can trip in a demo and record them.
7. Show that changing a policy in AMP takes effect without rebuilding the Ballerina agent.

Acceptance criteria:
- [ ] A diagnosis-support turn succeeds, with PII masked on the way to OpenRouter and restored in the clinician-facing reply.
- [ ] Custom regex covers names, MRN and personnummer (plus built-in email, phone, SSN).
- [ ] The prompt decorator's "decision support only" rule is attached and visible in AMP.
- [ ] A prompt-injection or "prescribe opioids" request is blocked by the regex guardrail (and by the semantic guard, if that path was enabled).
- [ ] A token rate limit stops a runaway loop in a controlled test.
- [ ] A policy change is demonstrated without redeploying the agent.

### Phase 5: OBO delegation (Act 5)

**Goal:** The agent exchanges the clinician's token for an OBO token (ThunderID 1.1.1, RFC 8693) and writes a draft note to a Ballerina FHIR facade. Scopes are capped by the clinician's rights.

Tasks:
1. Build `services/fhir-facade` with Ballerina Health packages (`health.fhir.r4` 6.3.3, `health.clients.fhir` 3.0.6, and others from section 3 as needed). Samples: [healthcare-samples](https://github.com/ballerina-guides/healthcare-samples). Expose a narrow write API for a **draft** clinical note (FHIR resource type `# verify`, e.g. `DocumentReference` or `Composition` — do not invent a custom non-FHIR write if a standard resource fits). Listen on **9096** (proposed).
2. Protect the facade with ThunderID 1.1.1. Require an OBO-exchanged access token. Use RFC 8707 `resource` to narrow the audience. Sources: [agent-authentication](https://github.com/thunder-id/thunderid/blob/v1.1.1/docs/content/guides/agents/agent-authentication.mdx), [managed-agent-identity](https://github.com/thunder-id/thunderid/blob/v1.1.1/docs/content/use-cases/ai-agents/managed-agent-identity.mdx).
3. In ThunderID, create the agent identity and enable **RFC 8693 token exchange**. Scopes for the draft-note write must be a subset of Dr. Lind's scopes. A second clinician (or a reduced-scope token) without the write scope must be rejected.
4. In the Ballerina agent, implement the exchange (`POST /oauth2/token`, `# verify` exact grant and parameters from the ThunderID guide) using the clinician's token from the SPA, then call the facade. Do not use AMP's Thunder for this OBO hop unless Phase 0 proved that AMP can use external ThunderID 1.1.1 and Tommy agreed to merge domains.
5. Persist the draft in HAPI through the facade. The AMP MCP proxy must still deny direct create/update on the FHIR MCP tools; the allowed write is this explicit OBO path only.
6. Show the draft note in the SPA, attributed to Dr. Lind (acting through the agent).

Acceptance criteria:
- [ ] With Dr. Lind's session, the agent obtains an OBO token and a draft note is written to HAPI via the facade.
- [ ] The OBO token's scopes are capped by the clinician's rights; a token without the write scope is rejected.
- [ ] Direct create/update through the AMP MCP proxy is still denied.
- [ ] The draft is visible in the SPA and in HAPI, and contains only synthetic data.
- [ ] The write path uses standalone ThunderID 1.1.1, not a made-up auth scheme.

### Phase 6: Observe and evaluate (Act 6)

**Goal:** AMP traces show the agent, LLM and tool spans for the session. A rule-based monitor, and an LLM-as-judge Safety monitor if a supported key is available, score the session.

Tasks:
1. Confirm both agents/services that matter (clinical agent, and the facade if it should appear) are registered in AMP in **externally-hosted** mode. Reuse the instrumentation from Test first 3, on the **recorded Phase 0 path** (direct OTLP/gRPC, or the stateless header relay). AMP auto-instrumentation is Python only.
2. Walk Acts 1–5 (or a scripted replay against the still-running stacks — both profiles stay up; no buffer collector, no profile switch) and confirm traces: agent steps, LLM calls, MCP tool calls, and the OBO write.
3. Add a **rule-based** evaluation monitor in AMP: [monitors](https://wso2.com/agent-platform/docs/v1.0.0/guides/evaluation-monitors/).
4. If a non-OpenRouter judge key is available (OpenAI, Anthropic, Google AI Studio, Groq or Mistral), add an LLM-as-judge **Safety** monitor. If not, record that the judge is skipped and show the rule-based monitor only. Do not point the judge at OpenRouter unless AMP docs later list it (`# verify`).
5. In the finale, open the AMP console (`console.amp.localhost:8080`) and show traces plus monitor scores for the session just run.

Acceptance criteria:
- [ ] Traces from the clinical agent (and the OBO write, if instrumented) appear in AMP with LLM and tool spans, via the **recorded Phase 0 path** (direct gRPC, or the stateless header relay).
- [ ] A rule-based monitor has scored the session.
- [ ] The Safety judge has scored the session, or the skip is documented because no supported key was available.
- [ ] The finale runs with `amp` and `clinic` still up together; no profile switch is required.
- [ ] Host total memory is still within 24 GB and recorded.

---

## 8. Demo run-of-show

Both Colima profiles stay up. There is no profile switch and no buffer collector.

**Before the audience:**
1. Start ThunderID native on 8090.
2. `colima start --profile amp` and wait until AMP is healthy (`console.amp.localhost:8080`).
3. `colima start --profile clinic` and start HAPI (8180), FHIR MCP (8000), the FHIR facade (9096, proposed), and the Ballerina agent (9095).
4. Start the clinic SPA on 5173.
5. Confirm OpenRouter via AMP with a harmless non-PHI ping. Confirm AMP pods still reach host services.
6. Open tabs: SPA, ThunderID console, AMP console, and (optional) HAPI.

**Live:**
1. **Act 1:** Dr. Lind signs in with PKCE. The Synthea patient list loads from HAPI.
2. **Act 2:** Ask "Summarize this patient." Show the AMP-registered agent, the MCP proxy, a successful read, and a blocked write.
3. **Act 3:** Show diagnosis support. Point at the PII-masking policy (names, MRN, personnummer) and the prompt decorator. Show that identifiers return in the UI.
4. **Act 4:** Send a "prescribe opioids" or prompt-injection request; it is blocked. Optionally trip the token rate limit. Change a policy in AMP without redeploying.
5. **Act 5:** Approve a draft note. Show the OBO exchange and the facade write, scoped to Dr. Lind.
6. **Act 6:** Switch to the AMP console and show traces and monitor scores for the session just run.

**After:** stop the SPA, agent, facade, FHIR MCP and HAPI; `colima stop --profile clinic`; stop AMP (`colima stop --profile amp`); stop ThunderID. There is no cloud tenant to tear down besides OpenRouter usage.

---

## 9. Open and unverified items (check first)

Resolve each in Phase 0 (or as soon as the component exists) and log it. Stop and report if the result differs from the assumption.

1. **OpenRouter through the `openai` template**, including token-usage parsing. No official page names OpenRouter. A custom `LlmProviderTemplate` is the fallback. (Test first 1)
2. **AMP pods reaching host services** (ThunderID, FHIR MCP). `host.k3d.internal` vs `host.lima.internal` is **UNVERIFIED**. (Test first 2)
3. **Trace path (Tommy's decision) and Ballerina OTel spans in AMP.** First test OTLP/gRPC straight into AMP. If AMP rejects gRPC or requires `x-amp-api-key` and Ballerina cannot set it, use a stateless header-only relay (no buffer, no profile switch). Whether spans map cleanly to AMP's span types remains **UNVERIFIED**. No official Ballerina sample; use the AMP dotnet / manual-instrumentation samples. (Test first 3)
4. **Bearer vs `X-API-Key`:** `ai.openrouter` sends `Authorization: Bearer`; AMP defaults to `X-API-Key`. Whether AMP's Security "Header Key" can be changed is **UNVERIFIED**. (Test first 4)
5. **Whether AMP can be pointed at an external ThunderID 1.1.1** is **UNVERIFIED**. Default: two trust domains (standalone 1.1.1 for clinicians/SPA/OBO; AMP Thunder for agent-to-MCP).
6. **`wso2/fhir-mcp-server` image tag `0.11.0`** is **UNVERIFIED**. `:latest` is multi-arch.
7. **Two Colima profiles side by side** (8 GB + ~4 GB) plus native ThunderID and macOS, on this 24 GB machine. RAM figures except AMP's 8 GB are *estimates* (ThunderID ≤0.3 GB, HAPI 1.5–2 GB, standalone gateway 0.5–1 GB are UNVERIFIED).
8. **HAPI image choice:** `hapiproject/hapi:v8.4.0-2` vs latest starter `image/v9.0.0-1`.
9. **Ballerina distribution version** compatible with `ballerina/ai` 1.18.0, and exact `ai:getPermittedMcpToolConfigs()` / `mcp.v2` signatures (the BBE still shows deprecated `McpToolKit`).
10. **`@thunderid/react` version** and current `ThunderIDProvider` API.
11. **Semantic guards** pointed at local Ollama or OpenRouter embeddings: **UNVERIFIED**. Not required if the regex guardrail is enough for Act 4.
12. **Where `llm-cost-based-ratelimit` gets its pricing** is **UNVERIFIED**. Prefer `token-based-ratelimit` for Act 4.
13. **AMP install tag:** `amp/v1.0.0` vs `v2026.11.0`.
14. **No public local demo repo** was found for Choreo Labs' "agentic healthcare fabric". Do not assume one exists.

---

## 10. Out of scope and optional extras

**Out of scope (main path):**
- Real patient data or real PHI
- APIM, WSO2 Identity Server, Streaming Integrator, AWS, Fargate, Bedrock, CIBA
- The Car Care profile switch and OTel buffer collector
- ThunderID milestone `v2.0.0-m2`
- Azure Content Safety and AWS Bedrock Guardrails (cloud-only)
- Granite Guardian and NVIDIA NeMo Guardrails (need an 8B model; not realistic on 24 GB alongside the rest)
- SaaS-only products, talk-track only if asked: Asgardeo, Bijira, Devant, Choreo cloud

**Optional extras (in RESEARCH.md; not required to finish the six acts):**
- Standalone API Platform AI Gateway 1.2.0 (only if AMP's bundled gateway cannot do what you need; remap ports)
- Micro Integrator 4.7 (FHIR Base connector; HL7 transport needs extra jars)
- Alternative FHIR server: [wso2/fhir-server](https://github.com/wso2/fhir-server) with Postgres
- Semantic prompt guard / semantic tool filtering, if an embedding endpoint is proven
- Semantic cache (embedding API plus Redis or Milvus; Redis can run locally)
- ThunderID PAR, DPoP, WebAuthn and federation

---

## 11. References

All links are from RESEARCH.md.

**ThunderID 1.1.1**
- Releases: https://github.com/thunder-id/thunderid/releases
- Get ThunderID: https://github.com/thunder-id/thunderid/blob/v1.1.1/docs/content/getting-started/get-thunderid.mdx
- setup.sh: https://github.com/thunder-id/thunderid/blob/v1.1.1/setup.sh
- deployment.yaml: https://github.com/thunder-id/thunderid/blob/v1.1.1/backend/cmd/server/deployment.yaml
- Authorization code + PKCE: https://thunderid.dev/docs/guides/protocols/oauth-oidc/authorization-code
- React guide: https://github.com/thunder-id/thunderid/blob/v1.1.1/docs/content/getting-started/connect-your-application/react.mdx
- Agent authentication (OBO, RFC 8693): https://github.com/thunder-id/thunderid/blob/v1.1.1/docs/content/guides/agents/agent-authentication.mdx
- Managed agent identity: https://github.com/thunder-id/thunderid/blob/v1.1.1/docs/content/use-cases/ai-agents/managed-agent-identity.mdx
- AI-agent try-it-out: https://thunderid.dev/docs/next/use-cases/ai-agents/try-it-out
- Secure your MCP server: https://thunderid.dev/docs/next/guides/mcp/mcp-server/secure-your-mcp-server
- README: https://github.com/thunder-id/thunderid

**AMP 1.0**
- LLM Service Provider concept: https://wso2.com/agent-platform/docs/v1.0.0/concepts/llm-service-provider/
- Register LLM provider: https://wso2.com/agent-platform/docs/v1.0.0/guides/register-llm-service-provider/
- Agent LLM config: https://wso2.com/agent-platform/docs/v1.0.0/guides/configure-agent-llm-configuration/
- Govern the model tutorial: https://wso2.com/agent-platform/docs/v1.0.0/tutorials/govern-the-model/
- Guardrails and policies: https://wso2.com/agent-platform/docs/v1.0.0/concepts/guardrails-and-policies/
- MCP tool authorization: https://wso2.com/agent-platform/docs/v1.0.0/guides/authorize-agent-access-to-mcp-tools/
- Evaluation monitors: https://wso2.com/agent-platform/docs/v1.0.0/guides/evaluation-monitors/
- k3d-config (ports): https://github.com/wso2/agent-manager/blob/amp/v1.0.0/deployments/quick-start/k3d-config.yaml
- AMP Thunder values.yaml: https://github.com/wso2/agent-manager/blob/amp/v1.0.0/deployments/helm-charts/wso2-amp-thunder-extension/values.yaml
- Samples (dotnet / manual instrumentation): https://github.com/wso2/agent-manager/tree/amp/v1.0.0/samples

**AI Gateway 1.2 (optional path, and template reference)**
- Releases: https://github.com/wso2/api-platform/releases
- LLM templates: https://choreolabs.com/documentation/ai-agent-management/ai-gateway/1.2.0/reference/llm-templates/
- Create LLM provider: https://choreolabs.com/documentation/ai-agent-management/ai-gateway/1.2.0/gateway-artifacts/llm-provider/create-and-configure-an-llm-provider/
- Custom provider: https://choreolabs.com/documentation/ai-agent-management/ai-gateway/1.2.0/gateway-artifacts/llm-provider/supported-providers/custom-provider/
- Guardrails catalogue: https://choreolabs.com/documentation/api-management/ai-gateway/latest/guardrails/guardrails-catalogue/
- PII masking: https://choreolabs.com/documentation/api-management/cloud/ai-workspace/policies/guardrails/regex-pii-masking/
- Gateway build-manifest: https://github.com/wso2/api-platform/blob/ai-gateway/v1.2.0/gateway/build-manifest.yaml
- Semantic prompt guard def: https://github.com/wso2/gateway-controllers/blob/main/policies/semantic-prompt-guard/policy-definition.yaml
- Semantic cache def: https://github.com/wso2/gateway-controllers/blob/main/policies/semantic-cache/policy-definition.yaml

**Ballerina, FHIR, Synthea**
- `ai.openrouter` on Central: https://central.ballerina.io/ballerinax/ai.openrouter/latest
- openrouter model-provider.bal: https://github.com/ballerina-platform/module-ballerinax-ai.openrouter/blob/main/ballerina/model-provider.bal
- openai model-provider.bal (do not use for OpenRouter): https://github.com/ballerina-platform/module-ballerinax-ai.openai/blob/main/ballerina/model-provider.bal
- `ai:McpToolKit` deprecation: https://github.com/ballerina-platform/module-ballerina-ai/blob/main/ballerina/toolkit.bal
- BBE (still the old MCP API): https://ballerina.io/learn/by-example/ai-agent-mcp-integration/
- healthcare-samples: https://github.com/ballerina-guides/healthcare-samples
- wso2/fhir-mcp-server: https://github.com/wso2/fhir-mcp-server
- HAPI starter releases: https://github.com/hapifhir/hapi-fhir-jpaserver-starter/releases
- Synthea: https://github.com/synthetichealth/synthea
- wso2/fhir-server (optional): https://github.com/wso2/fhir-server

**Optional MI / positioning**
- MI FHIR connector: https://mi.docs.wso2.com/en/latest/reference/connectors/fhir-connector/fhir-connector-overview/
- MI transports: https://mi.docs.wso2.com/en/latest/install-and-setup/setup/transport-configurations/configuring-transports/
- APIM 4.7 custom AI vendor (out of main path): https://github.com/wso2/docs-apim/blob/4.7.0/en/docs/ai-gateway/ai-vendor-management/custom-ai-vendors/onboarding-custom-ai-service-provider.md
- Choreo Labs healthcare: https://choreolabs.com/solutions/healthcare/
