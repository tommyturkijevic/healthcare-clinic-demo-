# Healthcare Clinic Agentic Demo (100% local, 24 GB M5): Research Report

Prepared by Brainy for Boss and Tommy, 1 Dec 2026.

**How to read this report**
- **UNVERIFIED** means I could not confirm it in a primary source.
- *estimate* and *suggestion* are my own numbers or design choices, not vendor statements.
- I checked registry manifests, GitHub releases and Ballerina Central on 1 Dec 2026.
- Nothing here has been run on the Mac yet.

## TL;DR
- **Agent Manager (AMP) 1.0 covers most of the governance on its own.** It bundles an AI Gateway, guardrails on its LLM providers, MCP proxies, per-agent tool scopes through its own Thunder, and traces and evals.
- Dropping APIM, IS, SI and MI frees enough RAM to **run AMP and the clinic stack side by side**. The Car Care plan's profile switch and buffer collector are no longer needed.
- **ThunderID 1.1.1** handles clinician sign-in for the SPA. It also gives agents their own identities and supports on-behalf-of (OBO) token exchange.
- **OpenRouter goes in through the stock `openai` template**, in both AMP and the standalone AI Gateway 1.2. Ballerina has a dedicated `ballerinax/ai.openrouter` module.
- **Guardrails that run fully locally:** PII masking (regex), regex, JSON-schema, word/sentence/length limits, URL, prompt-decorator and token rate limits. Semantic guards need an embedding endpoint. Granite and NeMo need an 8B model endpoint. Azure and Bedrock guardrails are cloud-only.

## 1. ThunderID

**Version and images**
- Latest stable is **v1.1.1** (18 Nov 2026), with a native macos-arm64 zip: [releases](https://github.com/thunder-id/thunderid/releases).
- v2.0.0-m2 (27 Nov) is a milestone build. Avoid it.
- The Docker image is `ghcr.io/thunder-id/thunderid:1.1.1` and is multi-arch (amd64 + arm64; I checked the manifest).
- **The tag has no `v` prefix.** The Car Care plan uses `:v1.1.1`, which is wrong.

**Running it**
- Binary: `./setup.sh`, then `./start.sh`. For dev, `./start.sh --bootstrap-and-serve --admin-password …` does both in one step.
- Compose: `docker compose -f oci://ghcr.io/thunder-id/thunderid-quick-start:latest up`.
- Source: [get-thunderid](https://github.com/thunder-id/thunderid/blob/v1.1.1/docs/content/getting-started/get-thunderid.mdx).
- Port **8090** (HTTPS, self-signed). The console is at https://localhost:8090/console.
- The admin user is `admin`. The password is random unless you set `ADMIN_PASSWORD` or pass `--admin-password`.
- Storage defaults to SQLite.
- Sources: [setup.sh](https://github.com/thunder-id/thunderid/blob/v1.1.1/setup.sh), [deployment.yaml](https://github.com/thunder-id/thunderid/blob/v1.1.1/backend/cmd/server/deployment.yaml).

**Sign-in for the SPA**
- OAuth 2.1 authorization code. PKCE is required for public clients: [authorization-code](https://thunderid.dev/docs/guides/protocols/oauth-oidc/authorization-code).
- React SDK: `@thunderid/react` (`<ThunderIDProvider baseUrl="https://localhost:8090">`).
- The default redirect and CORS origin is `http://localhost:5173`: [react guide](https://github.com/thunder-id/thunderid/blob/v1.1.1/docs/content/getting-started/connect-your-application/react.mdx).
- ThunderID also supports PAR, DPoP, WebAuthn and federation: [README](https://github.com/thunder-id/thunderid).

**Agents and machine-to-machine**
- Agents are first-class identities.
- An agent acting as itself uses client credentials (`POST /oauth2/token`).
- An agent acting for a user uses **RFC 8693 token exchange (OBO)**. Scopes are capped by the user's token, and RFC 8707 `resource` narrows the audience: [agent-authentication](https://github.com/thunder-id/thunderid/blob/v1.1.1/docs/content/guides/agents/agent-authentication.mdx).
- Lifecycle features: agent ID, owner, rotation, `private_key_jwt` and cascading revocation: [managed-agent-identity](https://github.com/thunder-id/thunderid/blob/v1.1.1/docs/content/use-cases/ai-agents/managed-agent-identity.mdx).
- Related guides: [AI-agent try-it-out](https://thunderid.dev/docs/next/use-cases/ai-agents/try-it-out), [Secure your MCP server](https://thunderid.dev/docs/next/guides/mcp/mcp-server/secure-your-mcp-server).

**RAM:** a Go binary on SQLite, *estimate* ≤0.3 GB (UNVERIFIED).

**Catch: AMP has its own Thunder**
- AMP bundles Thunder, pinned at 1.0.0 in amp/v1.0.0 and 1.0.2 in v2026.11.0: [values.yaml](https://github.com/wso2/agent-manager/blob/amp/v1.0.0/deployments/helm-charts/wso2-amp-thunder-extension/values.yaml).
- Whether AMP can be pointed at an external ThunderID 1.1.1 is **UNVERIFIED**.
- *Suggestion:* use two trust domains.
  - The standalone ThunderID 1.1.1 handles clinicians, the SPA, and OBO calls to the clinic API.
  - AMP's own Thunder handles agent-to-MCP tool authorization.

## 2. AI Gateway: OpenRouter and guardrails

**API Platform AI Gateway 1.2.0** (6 Aug 2026; a later `ai-gateway/v2026.09.24` tag also exists): [releases](https://github.com/wso2/api-platform/releases).

**OpenRouter setup**
- The gateway ships 7 provider templates: openai, azure-openai, anthropic, gemini, mistralai, awsbedrock and azureai-foundry: [templates](https://choreolabs.com/documentation/ai-agent-management/ai-gateway/1.2.0/reference/llm-templates/).
- To add OpenRouter, `POST :9090/api/management/v1/llm-providers` with:
  - `kind: LlmProvider`
  - `template: openai`
  - `upstream.url: https://openrouter.ai/api/v1`
  - `auth: {type: api-key, header: Authorization, value: "Bearer <key>"}`
- Source: [create provider](https://choreolabs.com/documentation/ai-agent-management/ai-gateway/1.2.0/gateway-artifacts/llm-provider/create-and-configure-an-llm-provider/).
- If the token-usage fields don't parse, use a custom `LlmProviderTemplate`: [custom provider](https://choreolabs.com/documentation/ai-agent-management/ai-gateway/1.2.0/gateway-artifacts/llm-provider/supported-providers/custom-provider/).
- No official page names OpenRouter, so end-to-end use (including token parsing) is **UNVERIFIED**.

**APIM 4.7 classic**
- OpenRouter would be added as a custom AI service provider (Admin Portal → AI Service Providers → Add, plus an OpenAPI spec): [docs-apim 4.7.0](https://github.com/wso2/docs-apim/blob/4.7.0/en/docs/ai-gateway/ai-vendor-management/custom-ai-vendors/onboarding-custom-ai-service-provider.md).
- *Suggestion:* leave APIM out. It costs 2–4 GB.

**Guardrails in the 1.2.0 image**

Sources: [build-manifest](https://github.com/wso2/api-platform/blob/ai-gateway/v1.2.0/gateway/build-manifest.yaml), [catalogue](https://choreolabs.com/documentation/api-management/ai-gateway/latest/guardrails/guardrails-catalogue/).

| Policy | Runs locally? |
|---|---|
| pii-masking-regex: built-in email, phone and SSN patterns plus custom regex; masks and restores, or redacts ([doc](https://choreolabs.com/documentation/api-management/cloud/ai-workspace/policies/guardrails/regex-pii-masking/)) | Yes |
| regex, json-schema, word-count, sentence-count, content-length, url | Yes |
| prompt-decorator, prompt-template, token-based-ratelimit, basic/advanced-ratelimit, llm-cost-based-ratelimit | Yes (where llm-cost gets its pricing is UNVERIFIED) |
| mcp-auth, mcp-authz, mcp-acl-list, mcp-ratelimit | Yes |
| semantic-prompt-guard, semantic-tool-filtering | Needs an embedding API (OPENAI, MISTRAL or AZURE_OPENAI type; the `embeddingEndpoint` is configurable) ([def](https://github.com/wso2/gateway-controllers/blob/main/policies/semantic-prompt-guard/policy-definition.yaml)). Pointing it at local Ollama or OpenRouter embeddings is UNVERIFIED |
| semantic-cache | Embedding API plus Redis or Milvus; Redis can run locally ([def](https://github.com/wso2/gateway-controllers/blob/main/policies/semantic-cache/policy-definition.yaml)) |
| granite-guardian-prompt-injection, nvidia-nemoguard-content-safety | Needs an OpenAI-compatible endpoint serving an 8B model; not realistic alongside the rest on 24 GB (*estimate*) |
| azure-content-safety, aws-bedrock-guardrail | Cloud only |

## 3. Agent Manager 1.0: guardrails, not just observability

**LLM Service Provider**
- It's an org-level resource deployed to AMP's bundled AI Gateway.
- Agents get an invoke URL and a platform-issued API key, and never see the upstream key: [concept](https://choreolabs.com/agent-platform/docs/v1.0.0/concepts/llm-service-provider/).
- It covers access control, inbound auth (`X-API-Key` by default), and request and token rate limits.
- Guardrails stack at three levels: provider-global, per-operation and per-agent binding.
- Sources: [register](https://choreolabs.com/agent-platform/docs/v1.0.0/guides/register-llm-service-provider/), [agent config](https://choreolabs.com/agent-platform/docs/v1.0.0/guides/configure-agent-llm-configuration/), [tutorial](https://choreolabs.com/agent-platform/docs/v1.0.0/tutorials/govern-the-model/).
- The guardrail menu is whatever the gateway image reports.
  - Guardrails that call an external service sit behind capability flags plus Helm system parameters.
  - Regex and word-count need nothing extra: [guardrails & policies](https://choreolabs.com/agent-platform/docs/v1.0.0/concepts/guardrails-and-policies/).

**OpenRouter in AMP**
- Pick the OpenAI template, then edit Connection → Provider Endpoint (the docs show it as editable).
- Using OpenRouter there is **UNVERIFIED**.

**MCP proxies**
- Register an MCP proxy, set Security → OAuth, define scopes over tools, bundle the scopes into roles, then assign roles to agents. That gives per-tool authorization at the gateway.
- Tools not covered by any scope are allowed by default: [MCP tool authz](https://choreolabs.com/agent-platform/docs/v1.0.0/guides/authorize-agent-access-to-mcp-tools/).

**Evals (separate from guardrails)**
- Monitors run after the fact: rule-based checks, or LLM-as-judge with a Safety evaluator: [monitors](https://choreolabs.com/agent-platform/docs/v1.0.0/guides/evaluation-monitors/).
- Judge providers are OpenAI, Anthropic, Google AI Studio, Groq and Mistral only. OpenRouter isn't listed, so the judge needs one of those keys.

**Tracing**
- Auto-instrumentation is Python only.
- A Ballerina agent sends OTel traces as an externally-hosted agent. Whether those spans map cleanly to AMP's span types is **UNVERIFIED**.
- References: the [manual-instrumentation and dotnet samples](https://github.com/wso2/agent-manager/tree/amp/v1.0.0/samples).

## 4. Ballerina agent with OpenRouter

**Module versions on Central:** `ballerina/ai` 1.18.0, `ballerinax/ai.openrouter` 1.0.3, `ai.openai` 1.6.0, `ballerina/mcp` 1.5.0: [ai.openrouter](https://central.ballerina.io/ballerinax/ai.openrouter/latest).

**Which module to use**
- Use `ai.openrouter`.
  - `modelType` is a free string, e.g. `"anthropic/claude-3.5-sonnet"`.
  - `serviceUrl` defaults to `https://openrouter.ai/api/v1` and can be overridden to point at the AMP invoke URL or the gateway.
  - Source: [model-provider.bal](https://github.com/ballerina-platform/module-ballerinax-ai.openrouter/blob/main/ballerina/model-provider.bal).
- Don't use `ai.openai`. Its `modelType` is a closed enum (`OPEN_AI_MODEL_NAMES`), so OpenRouter model IDs won't compile: [source](https://github.com/ballerina-platform/module-ballerinax-ai.openai/blob/main/ballerina/model-provider.bal).

```ballerina
import ballerina/ai;
import ballerinax/ai.openrouter;
configurable string llmKey = ?;   // AMP-issued key, or OpenRouter key
configurable string llmUrl = ?;   // AMP invoke URL, or https://openrouter.ai/api/v1
final ai:ModelProvider model = check new openrouter:ModelProvider(llmKey,
    modelType = "anthropic/claude-3.5-sonnet", serviceUrl = llmUrl);
final ai:McpToolKit fhir = check new ("http://<amp-gw>/fhir/mcp"); // + OAuth2 client-credentials auth
final ai:Agent clinicalAgent = check new (systemPrompt = {role: "Clinical assistant",
    instructions: "Decision support only; cite FHIR resources."}, tools = [fhir], model = model);
```

**Caveats**
- `ai:McpToolKit` is deprecated in 1.18. The replacement is `ai:getPermittedMcpToolConfigs` with the `ballerina/mcp.v2` client: [toolkit.bal](https://github.com/ballerina-platform/module-ballerina-ai/blob/main/ballerina/toolkit.bal). The [BBE](https://ballerina.io/learn/by-example/ai-agent-mcp-integration/) still uses the old one.
- The module sends `Authorization: Bearer …`, but AMP's inbound auth defaults to `X-API-Key`. Whether AMP's Security "Header Key" can be changed to match is **UNVERIFIED**.

## 5. Healthcare building blocks

**Ballerina Health on Central**
- Packages:
  - `health.fhir.r4` 6.3.3
  - `health.fhir.r4.international401` 4.0.5
  - `health.fhir.r4.uscore501` 3.0.1
  - `health.fhir.r4.parser` 7.1.1
  - `health.clients.fhir` 3.0.6
  - `health.hl7v2` 3.0.11
- Samples include a FHIR facade, IPS `$summary`, HL7v2→FHIR, FHIRPath redaction and SMART bulk export: [healthcare-samples](https://github.com/ballerina-guides/healthcare-samples).

**FHIR MCP server:** [wso2/fhir-mcp-server](https://github.com/wso2/fhir-mcp-server) 0.11.0 (29 Oct 2026)
- Tools: get_capabilities, search, read (incl. `$everything`), create, update and delete.
- Transports: stdio, SSE and streamable HTTP on port 8000. It supports SMART-on-FHIR auth.
- For local use set `FHIR_SERVER_DISABLE_AUTHORIZATION=True`.
- `ghcr.io/wso2/fhir-mcp-server:latest` is multi-arch. The `0.11.0` image tag is **UNVERIFIED**.

**FHIR server**
- HAPI `hapiproject/hapi:v8.4.0-2` is multi-arch and defaults to port 8080. The latest starter release is `image/v9.0.0-1`: [starter](https://github.com/hapifhir/hapi-fhir-jpaserver-starter/releases).
- RAM *estimate* 1.5–2 GB.
- Alternative: the Go-based [wso2/fhir-server](https://github.com/wso2/fhir-server) with Postgres.

**Synthetic data:** [Synthea](https://github.com/synthetichealth/synthea) needs JDK 17+. `./run_synthea -p 50` generates FHIR R4 bundles; POST them to HAPI.

**MI 4.7 (optional):** has a FHIR Base connector, and an HL7 transport that needs extra jars.
- Sources: [MI FHIR](https://mi.docs.wso2.com/en/latest/reference/connectors/fhir-connector/fhir-connector-overview/), [transports](https://mi.docs.wso2.com/en/latest/install-and-setup/setup/transport-configurations/configuring-transports/).

**Official positioning:** Choreo Labs markets an "agentic healthcare fabric" (PHI masking, an ePA agent): [solutions/healthcare](https://choreolabs.com/solutions/healthcare/). I found no public local demo repo for it (UNVERIFIED that one exists).

## 6. Memory budget and ports

*Suggestion:* two Colima profiles running side by side: AMP at 8 GB, and a ~4 GB `clinic` profile.

| Component | Host ports | RAM |
|---|---|---|
| AMP 1.0 on k3d (bundles gateway, Thunder 1.0.0, OpenSearch) | 8080, 8443, 6550, 10082, 19080, 19443, 11080, 11085, 11082 ([k3d-config](https://github.com/wso2/agent-manager/blob/amp/v1.0.0/deployments/quick-start/k3d-config.yaml)); console at console.amp.localhost:8080 | 8 GB VM (documented minimum) |
| ThunderID 1.1.1 (native) | 8090 | ~0.3 GB* |
| HAPI FHIR | remap 8080 → 8180 | 1.5–2 GB* |
| FHIR MCP server | 8000 | ~0.3 GB* |
| Ballerina clinical agent(s) | 9095 (avoid 9090) | 0.3–0.5 GB* each |
| Clinic SPA (Vite) | 5173 | ~0.3 GB* |
| Optional: standalone AI Gateway 1.2 | 8080, 8443, 9090, 9094 → remap (e.g. 8280, 8643) | 0.5–1 GB* (UNVERIFIED) |
| Optional: MI 4.7 | 8290, 8253, 9164 | ~1 GB |
| macOS and apps | n/a | 5–6 GB* |
| **Total** | | **~16–18 GB\*, fits** |

\* *estimate*

**Open risk:** can AMP's gateway pods (inside k3d inside Colima) reach host services such as the FHIR MCP server and ThunderID? Whether `host.k3d.internal` or `host.lima.internal` works is **UNVERIFIED**. Test this first.

## 7. What carries over from Agentic Car Care (/workspace/agentic-car-care/BUILD_PLAN.md)
- **Keep:**
  - The verify-first rules and the VERIFICATION_LOG.md / RUNBOOK.md habit.
  - The Ballerina agent and MCP toolkit pattern (now on `ai.openrouter`).
  - The AMP externally-hosted agent mode.
  - The Colima/k3d setup.
  - The "SaaS out of scope" list.
- **Drop:**
  - IS, APIM, SI, AWS/Fargate/Bedrock and CIBA.
  - The profile switch and buffer collector.
- **Fix:**
  - The ThunderID image tag is `1.1.1`, without the `v`.
  - `ballerina/ai` is now 1.18.0.

## 8. Proposed demo storyline (*suggestion*)

**Act 1: Clinician sign-in.**
- Dr. Lind logs into the clinic SPA through ThunderID (auth code + PKCE, `@thunderid/react`).
- The Synthea patient list loads from HAPI.
- *Shows:* human identity on a standards-based IdP.

**Act 2: "Summarize this patient."**
- The Ballerina agent is registered in AMP as an external agent and gets a scoped token from AMP's Thunder.
- It calls the FHIR MCP server through an AMP MCP proxy. `fhir:read` (search/read) is allowed; create/update is denied, so a write attempt is blocked per tool.
- *Shows:* agent identity and MCP governance.

**Act 3: Diagnosis support with PHI protection.**
- LLM calls go through the AMP LLM provider to OpenRouter.
- PII masking (custom regex for names, MRN and personnummer) hides identifiers from the model and restores them in the reply.
- A prompt decorator enforces a "decision support only" rule.
- *Shows:* local guardrails; the cloud LLM never sees PHI.

**Act 4: Unsafe prompt blocked.**
- A prompt-injection or "prescribe opioids" request trips a regex guardrail (or the semantic guard, if an embedding endpoint is available).
- A token rate limit caps runaway loops.
- *Shows:* enforcement at the gateway; policies change without a redeploy.

**Act 5 (optional): Delegation.**
- The agent exchanges the clinician's token for an OBO token (ThunderID, RFC 8693) and writes a draft note to a Ballerina FHIR facade.
- Its scopes are capped by the clinician's rights.
- *Shows:* acting on behalf of a user.

**Act 6: Observe and evaluate.**
- AMP traces show the agent, LLM and tool spans.
- A rule-based monitor plus an LLM-as-judge Safety monitor score the session (the judge needs a non-OpenRouter key).
- *Shows:* accountability.

## Test first (biggest unknowns)
1. OpenRouter through the `openai` template, including token-usage parsing.
2. AMP pods reaching services on the host (ThunderID, FHIR MCP).
3. Ballerina OTel spans rendering correctly in AMP.
4. Bearer vs `X-API-Key` header mismatch between `ai.openrouter` and the AMP LLM provider.
