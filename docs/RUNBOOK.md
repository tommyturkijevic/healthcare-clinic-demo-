# RUNBOOK

_Started 2026-12-22. Runtime: everything in AMP's k3d cluster (Colima profile `agent-manager`), namespace `clinic`. See BUILD_PLAN.md section 0._

## Agent Manager (shared AMP 1.0.0, project `clinic`)

```bash
infra/amp/setup.sh provider   # clinic-openrouter provider (built-in API-Key security; policies in clinic-provider-policies.json)
infra/amp/setup.sh agent      # create clinical-agent (docker build from public repo) or start a build of origin/<branch>
infra/amp/setup.sh agentkey   # re-issue the agent's LLM proxy key + redeploy (after ANY provider auth change)
infra/amp/bin/amctl agent build list clinical-agent --project clinic
infra/amp/bin/amctl agent traces clinical-agent --project clinic --env default
infra/amp/bin/amctl agent traces export clinical-agent --project clinic --env default --since 1h
# call the agent (key in .env CLINICAL_AGENT_API_KEY)
curl -H "X-API-Key: $CLINICAL_AGENT_API_KEY" -H 'Content-Type: application/json' \
  -d '{"message":"..."}' http://default-default.am-gateway.localhost:19080/clinical-agent/chat
```

After a VM boot: re-add `host.k3d.internal` to the k3d node's /etc/hosts and CoreDNS NodeHosts, or agent image pulls fail (ImagePullBackOff). `up.sh` will do this.
Code change to the agent: commit, push, `infra/amp/setup.sh agent`.

## Clinic namespace (ThunderID, later HAPI / FHIR MCP / facade)

```bash
infra/k8s/deploy.sh thunderid     # ThunderID 1.1.2 (official chart), bootstrap from infra/thunderid/clinic-resources.yaml.tmpl + .env
infra/k8s/deploy.sh status
# console: http://idp.clinic.localhost:8080/console  (admin / THUNDERID_ADMIN_PASSWORD in .env)
(cd spa/clinic-spa && npm install && npx vite --host 127.0.0.1)   # http://localhost:5175
node tools/ui-check/signin.mjs    # headless sign-in check for Dr. Lind and Nurse Kim (uses installed Google Chrome)
```

Users (synthetic): Dr. Lind (`lind`, Physician: patients:read + notes:draft), Nurse Kim (`kim`, Nurse: patients:read). Passwords are in `.env`.
Changing the bootstrap: the chart's setup job runs on first install only. To re-import changed resources, uninstall and reinstall the release (SQLite on a PVC; `helm uninstall thunderid -n clinic && kubectl -n clinic delete pvc -l app.kubernetes.io/instance=thunderid`) or edit in the console. `# verify` the cleanest path when we first need it.

## Patient data (Phase 2)

```bash
infra/k8s/deploy.sh hapi                 # HAPI FHIR v9.0.0-1, H2 file DB on PVC hapi-data
services/synthea/generate.sh             # 50 synthetic patients (fixed seeds), needs JDK 17+
python3 -I services/synthea/overlay.py   # + Skatteverket test personnummer + MRN -> output/fhir-overlay, output/cohort.csv
services/synthea/load.sh                 # POST bundles to HAPI (temporary port-forward 18180)
infra/k8s/deploy.sh facade               # build image in the VM, k3d image import, deploy; http://api.clinic.localhost:8080
```

Reset the data: `kubectl -n clinic delete deploy/hapi-fhir pvc/hapi-data`, then `deploy.sh hapi` and `load.sh` again.

## MCP in Agent Manager + Act 2 (Phase 3)

```bash
infra/k8s/deploy.sh fhirmcp        # wso2/fhir-mcp-server (digest-pinned) in ns clinic
infra/amp/setup.sh mcp             # amp-api hostAlias (shared, approved), proxy clinic-fhir, scopes, role, binding
infra/amp/setup.sh settings        # agent endpoint timeout 120 s
infra/amp/setup.sh agent           # build + deploy the agent from origin/main
node tools/ui-check/act2.mjs       # headless Act 2 check (summary + blocked write)
demorun/run.sh                     # recorded walkthrough (visible Chrome, notes on screen)
```

If public-sector-demo's `setup.sh mcp` runs after ours, it replaces amp-api's hostAliases list and drops our
entry. Running proxies keep working; re-run `infra/amp/setup.sh mcp` before changing the clinic-fhir proxy.

## Guardrails (Phase 4, Acts 3 and 4)

```bash
infra/amp/setup.sh guardrails                       # regex block, PII mask/restore, decision-support decorator, 300k tokens/h
infra/amp/setup.sh guardrails --token-limit 4000/2m # demo the token limit (re-run without the flag afterwards)
tools/phase4/verify.sh [--token-test]               # proves Acts 3 and 4; restores the normal guardrails when done
```

- Policies live on the clinical agent's own LLM route (`infra/amp/clinic-agent-guardrails.json`); a change is live on
  the gateway at once, without rebuilding or redeploying the agent.
- The NAME entity is generated from the cohort's names in HAPI each time `guardrails` runs (a stand-in for name
  recognition). Re-run it after reloading Synthea data.
- `verify.sh` turns on payload logging (`log-message`) for its duration: the gateway log then holds synthetic
  prompts. It switches it off on exit.

## On-behalf-of draft notes (Phase 5, Act 5)

```bash
infra/k8s/deploy.sh thunderid      # ThunderID with the clinical agent's identity (template; bootstrap runs on install)
infra/k8s/deploy.sh agentnet       # one NetworkPolicy: agent namespace -> clinic API :8080
infra/k8s/deploy.sh facade         # clinic API with POST/GET /notes
infra/amp/setup.sh agentenv        # agent env: LLM model + ThunderID client secret (sensitive)
python3 tools/phase5/verify.py     # exchange matrix, /notes rules, Lind vs Kim through the agent; cleans up its drafts
demorun/reset-notes.sh             # remove the agent's drafts before a recording
```

- `CLINIC_AGENT_OBO_SECRET` in `.env` is generated once; it is the agent's client secret in ThunderID and in Agent
  Manager (sensitive env var). Changing it means re-running `deploy.sh thunderid` (reinstall) and `setup.sh agentenv`.
- Adding resources to the ThunderID template needs a reinstall: `helm uninstall thunderid`, delete the PVCs
  `thunderid-certs-pvc`, `thunderid-database-pvc`, `thunderid-secrets-pvc` (never `hapi-data`), then `deploy.sh thunderid`.
  Signed-in sessions end; the clinic API and the agent fetch the new keys.

## Evaluation (Phase 6, Act 6)

```bash
infra/amp/setup.sh monitors            # continuous "Clinic session checks", every 5 min (rule-based, clinic-monitor.json)
infra/amp/setup.sh monitors --past 30  # one-off "Last demo session" over the last 30 min; runs at once (the demo does this)
```

If every monitor run fails with "Token request failed: HTTP 401": the org's eval client secret is out of step with AMP
Thunder. With Tommy's OK (shared platform): back up and delete the org's row in `agentmanager.org_publisher_credentials`
(DB password from secret `amp-postgresql`, never printed), then create a monitor: AMP regenerates the client secret.
LLM-judge evaluators need an OpenAI / Anthropic / Google / Groq / Mistral key (none configured).

## Start and shut down

```bash
./up.sh            # start Colima + k3d if needed, wait for Agent Manager, clinic services and the agent,
                   # reset the guardrail policy, start the clinic app (5175); safe to run any time
./down.sh          # stop the clinic app (5175) and the agent-manager Colima VM: frees its 16 GB, deletes nothing
./down.sh --app    # stop only the clinic app's dev server
colima start --profile agent-manager   # bring everything back (pods restart by themselves), then demorun/run.sh
```
The agent-manager VM is shared with the public-sector (alvkulla) demo; stopping it stops that demo too.
