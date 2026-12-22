#!/usr/bin/env bash
# Agent Manager configuration for the clinic demo. Idempotent. Usage: infra/amp/setup.sh [login|project|provider|gitsecret|agent|agentkey|mcp|settings|guardrails|agentenv|monitors|all]
#   guardrails [--token-limit N/DUR] [--log-payload]: Phase 4 policies on the agent's LLM route (no redeploy)
# Shares AMP 1.0.0 (k3d amp-local) with the alvkulla project: never touch alvkulla's project, provider or agents.
# Findings reused from ~/src/wso2/public-sector-demo (see BUILD_PLAN.md section 0):
#   * never delete and recreate an LLM provider (orphan route on the gateway)
#   * provider PUT replaces the whole provider, needs `template`, skips the template's "Bearer " prefix, and only
#     reaches the gateway after a new deployment (base=current)
#   * the repo is PUBLIC (Tommy, 22 Dec): no git secret. A per-run ExternalSecret synced ~20-40 s after checkout started
#     (ESO backlog in workflows-default), so private-repo builds failed with "could not read Username".
#     `gitsecret` is kept only for a private fork. OpenBao runs in dev mode and loses git secrets on a VM restart.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
A="$ROOT/infra/amp/bin/amctl"
CTX=k3d-amp-local
PROJECT=clinic
PROVIDER=clinic-openrouter
GATEWAY_NAME=api-platform-default-default
GIT_SECRET=github-clinic
ENV_FILE="$ROOT/.env"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

envval() { grep -E "^$1=" "$ENV_FILE" | head -1 | cut -d= -f2-; }
setenv() { # setenv KEY VALUE: write into .env without printing
  grep -v "^$1=" "$ENV_FILE" > "$TMP/env" || true; printf '%s=%s\n' "$1" "$2" >> "$TMP/env"; cat "$TMP/env" > "$ENV_FILE"; chmod 600 "$ENV_FILE"; }
api() { "$A" api "$@"; }
json() { python3 -c "import sys,json; d=json.load(sys.stdin); print($1)"; }

[ -x "$A" ] || { mkdir -p "$ROOT/infra/amp/bin"
  gh release download amp/v1.0.0 -R wso2/agent-manager -p 'amctl_v1.0.0_darwin_arm64.tar.gz' -D "$ROOT/infra/amp/bin" --clobber
  tar -xzf "$ROOT/infra/amp/bin/amctl_v1.0.0_darwin_arm64.tar.gz" -C "$ROOT/infra/amp/bin"; }

login() {
  local s; s="$(kubectl --context $CTX -n amp-thunder get configmap amp-thunder-bootstrap -o json | python3 -c "
import sys,json,re; d=json.load(sys.stdin)['data']['50-amp-api-client.yaml']; print(re.search(r'clientSecret:\s*\"?([^\"\n]+)',d).group(1).strip())")"
  setenv AMP_API_CLIENT_SECRET "$s"
  "$A" login --url http://api.amp.localhost:8080 --client-id amp-api-client --client-secret "$s" >/dev/null
  echo "✓ amctl logged in (amp-api-client)"
}

gateway_uuid() { "$A" gateway list | awk -v n="$GATEWAY_NAME" '$1==n{print $2}'; }

project() {
  "$A" project list | awk '{print $1}' | grep -qx "$PROJECT" || \
    "$A" project create "$PROJECT" --display-name "Healthcare clinic" --description "Clinical decision-support agents (Synthea synthetic data only)" >/dev/null
  echo "✓ project $PROJECT"
}

provider_body() { # provider_body <out.json> [create]
  python3 - "$1" "${2:-}" "$(gateway_uuid)" <<'EOF'
import json, os, sys
out, mode, gw = sys.argv[1], sys.argv[2], sys.argv[3]
env = dict(l.strip().split("=", 1) for l in open(".env") if "=" in l and not l.startswith("#"))
pol_file = "infra/amp/clinic-provider-policies.json"
pol = json.load(open(pol_file)) if os.path.exists(pol_file) else {}
key = env["OPENROUTER_API_KEY"] if mode == "create" else "Bearer " + env["OPENROUTER_API_KEY"]   # PUT skips the template prefix
body = {"name": "OpenRouter (clinic)", "version": "v1.0", "context": "/clinic/openrouter", "template": "openai",
        "description": "OpenRouter via the openai template: model provider for the healthcare clinic demo",
        "upstream": {"main": {"url": "https://openrouter.ai/api/v1", "auth": {"type": "api-key", "header": "Authorization", "value": key}}},
        "accessControl": {"mode": "allow_all"}, "gateways": [gw], **pol}
if mode == "create":
    body["id"] = "clinic-openrouter"
json.dump(body, open(out, "w"))
EOF
}

provider() {
  local uuid
  uuid="$(api "/orgs/{org}/llm-providers/$PROVIDER" 2>/dev/null | json "d.get('uuid','')" 2>/dev/null || true)"
  if [ -z "$uuid" ]; then
    provider_body "$TMP/p.json" create
    uuid="$(api -X POST "/orgs/{org}/llm-providers" --input "$TMP/p.json" | json "d['uuid']")"
    echo "✓ LLM provider $PROVIDER created ($uuid)"
  else
    provider_body "$TMP/p.json"
    api -X PUT "/orgs/{org}/llm-providers/$uuid" --input "$TMP/p.json" >/dev/null
    api -X POST "/orgs/{org}/llm-providers/$uuid/deployments" -f name="dep-$(date +%s)" -f base=current -f gatewayId="$(gateway_uuid)" >/dev/null
    echo "✓ LLM provider $PROVIDER updated and redeployed"
  fi
  rm -f "$TMP/p.json"
}

gitsecret() {
  [ -n "$(envval GITHUB_PAT)" ] || { echo "! GITHUB_PAT missing in .env (fine-grained, read-only Contents on healthcare-clinic-demo-)"; return 1; }
  python3 - "$TMP/gs.json" "$GIT_SECRET" <<'EOF'
import json, sys
env = dict(l.strip().split("=", 1) for l in open(".env") if "=" in l and not l.startswith("#"))
json.dump({"name": sys.argv[2], "type": "basic-auth", "credentials": {"username": "tommyturkijevic", "password": env["GITHUB_PAT"]}}, open(sys.argv[1], "w"))
EOF
  api -X DELETE "/orgs/{org}/git-secrets/$GIT_SECRET" >/dev/null 2>&1 || true
  api -X POST "/orgs/{org}/git-secrets" --input "$TMP/gs.json" >/dev/null
  rm -f "$TMP/gs.json"
  echo "✓ git secret $GIT_SECRET (re-created)"
}

agent() {
  local a=clinical-agent branch; branch="$(git rev-parse --abbrev-ref HEAD)"
  if api "/orgs/{org}/projects/$PROJECT/agents/$a" >/dev/null 2>&1; then
    local head; head="$(git ls-remote origin "refs/heads/$branch" | cut -c1-40)"
    "$A" agent build create "$a" --project "$PROJECT" --commit "$head" >/dev/null
    echo "✓ agent $a: build from ${head:0:7} ($branch) started"; return
  fi
  GIT_BRANCH="$branch" python3 - "infra/amp/agents/$a.yaml.tmpl" "$TMP/$a.yaml" <<'PY'
import os, re, sys
env = dict(l.strip().split("=", 1) for l in open(".env") if "=" in l and not l.startswith("#"))
env["GIT_BRANCH"] = os.environ["GIT_BRANCH"]
open(sys.argv[2], "w").write(re.sub(r"\{\{([A-Z_]+)\}\}", lambda m: env[m.group(1)], open(sys.argv[1]).read()))
PY
  "$A" agent create -f "$TMP/$a.yaml" --project "$PROJECT" >/dev/null; rm -f "$TMP/$a.yaml"
  echo "✓ agent $a created (build from $branch started)"
}

# Agent endpoint timeout: AMP generates the agent's RestApi with resilience.timeout 30s, and a summary with several
# tool calls can take longer (the gateway then closes the connection with an empty reply while the agent finishes).
# AMP 1.0.0 exposes the per-agent setting through deploy-settings (1-3600 s).
settings() {
  printf '{"environmentName":"default","resilienceTimeoutSeconds":120}' > "$TMP/ds.json"
  api -X PUT "/orgs/{org}/projects/$PROJECT/agents/clinical-agent/deploy-settings" --input "$TMP/ds.json" >/dev/null
  echo "✓ clinical-agent endpoint timeout 120 s"
}

# --- MCP proxy "clinic-fhir" (Phase 3) -------------------------------------------------------------------------
# * AMP refuses MCP upstreams that resolve to private IPs (ssrf.ValidateURL, no switch), in-cluster Services too.
#   It checks only at registration/update, inside amp-api, and never dials the upstream; the gateway resolves the
#   real Service. So amp-api gets a hostAlias <upstream host> -> 1.1.1.1 (public placeholder, never contacted).
#   SHARED-PLATFORM change, approved by Tommy 22 Dec 2026. Appended with a JSON patch so alvkulla's entry stays.
#   alvkulla's setup.sh uses a merge patch that replaces the list: re-run this step before changing the proxy.
# * Unmapped tools are default-permit and tools/list is not filtered: every tool is mapped (access JSON).
MCP_PROXY=clinic-fhir
MCP_UPSTREAM_HOST=fhir-mcp.clinic.svc.cluster.local

mcp_ssrf() {
  local has; has="$(kubectl --context $CTX -n wso2-amp get deploy amp-api -o jsonpath='{.spec.template.spec.hostAliases}')"
  grep -q "$MCP_UPSTREAM_HOST" <<<"$has" && return
  local entry='{"ip":"1.1.1.1","hostnames":["'"$MCP_UPSTREAM_HOST"'"]}' op
  if [ -n "$has" ]; then op='[{"op":"add","path":"/spec/template/spec/hostAliases/-","value":'"$entry"'}]'
  else op='[{"op":"add","path":"/spec/template/spec/hostAliases","value":['"$entry"']}]'; fi
  kubectl --context $CTX -n wso2-amp patch deploy amp-api --type json -p "$op" >/dev/null 2>&1
  kubectl --context $CTX -n wso2-amp rollout status deploy/amp-api --timeout=240s >/dev/null
  for _ in $(seq 1 30); do curl -sf -o /dev/null -m 5 http://api.amp.localhost:8080/.well-known/oauth-protected-resource && break; sleep 4; done
  login >/dev/null
  echo "✓ amp-api: hostAlias $MCP_UPSTREAM_HOST -> 1.1.1.1 (registration check only)"
}

mcp() {
  mcp_ssrf
  local env_uuid
  env_uuid="$(api "/orgs/{org}/environments" | json "[e.get('uuid') or e['id'] for e in (d if isinstance(d,list) else d.get('environments',[])) if e['name']=='default'][0]")"
  # The live tools/list is the source of truth (stateful server: initialize first, then reuse Mcp-Session-Id).
  kubectl --context $CTX -n clinic exec -i deploy/fhir-mcp -- python - http://localhost:8000/mcp < tools/mcp_tools.py > "$TMP/tools.json"
  python3 infra/amp/mcp_plan.py proxy "$env_uuid" "$TMP"
  if api "/orgs/{org}/mcp-proxies/$MCP_PROXY" >/dev/null 2>&1; then
    api -X PUT "/orgs/{org}/mcp-proxies/$MCP_PROXY" --input "$TMP/proxy.json" >/dev/null
  else
    api -X POST "/orgs/{org}/mcp-proxies" --input "$TMP/proxy.json" >/dev/null
  fi
  echo "✓ MCP proxy $MCP_PROXY -> http://$MCP_UPSTREAM_HOST:8000/mcp (AgentID security, $(json "len(d)" < "$TMP/tools.json") tools)"
  local have a f
  have="$(api "/orgs/{org}/mcp-proxies/$MCP_PROXY/scopes" | json "' '.join(x['action'] for x in (d if isinstance(d,list) else d.get('scopes',[])))")"
  for f in "$TMP"/scope-*.json; do
    a="$(basename "$f" .json)"; a="${a#scope-}"
    if grep -qw "$a" <<<"$have"; then api -X PUT "/orgs/{org}/mcp-proxies/$MCP_PROXY/scopes/$a" --input "$f" >/dev/null
    else api -X POST "/orgs/{org}/mcp-proxies/$MCP_PROXY/scopes" --input "$f" >/dev/null; fi
    echo "✓ scope $MCP_PROXY:$a -> $(json "', '.join(d['tools'])" < "$f")"
  done
  # Roles on the agents' AgentIDs (environment "default"). Only this project's agents.
  local R=/orgs/{org}/environments/default/agent-identities
  api "$R/agents" > "$TMP/agents.json"
  api "$R/roles?limit=100" > "$TMP/roles.json"
  python3 infra/amp/mcp_plan.py roles "$PROJECT" "$TMP" > "$TMP/role-plan.txt"
  local name rid aid agent
  while read -r name rid aid agent; do
    if [ "$rid" = "-" ]; then rid="$(api -X POST "$R/roles" --input "$TMP/role-$name.json" | json "d['id']")"
    else api -X PUT "$R/roles/$rid" --input "$TMP/role-$name.json" >/dev/null; fi
    printf '{"assignments":[{"id":"%s","type":"agent"}]}' "$aid" > "$TMP/assign.json"
    api -X POST "$R/roles/$rid/assignments/add" --input "$TMP/assign.json" >/dev/null 2>&1 || true
    echo "✓ role $name -> $agent ($(json "' '.join(d['scopes'])" < "$TMP/role-$name.json"))"
  done < "$TMP/role-plan.txt"
  # Bind the proxy to the agent: AMP injects the proxy URL as CLINIC_FHIR_MCP_URL (a dedicated name: binding onto a
  # BAL_CONFIG_VAR_* that also exists in the create-time env flip-flopped per pod in public-sector-demo).
  # `mcp set` redeploys the agent and can outlive amctl's 30 s timeout: tolerate, then verify.
  "$A" agent mcp set clinical-agent --project "$PROJECT" --name fhir --env default --proxy "$MCP_PROXY" \
    --url-env CLINIC_FHIR_MCP_URL --description "Clinic FHIR via the Agent Manager MCP proxy (read-only)" >/dev/null 2>&1 || sleep 15
  "$A" agent mcp list clinical-agent --project "$PROJECT" 2>/dev/null | grep -q '^fhir\b' || { echo "✗ could not bind $MCP_PROXY to clinical-agent"; return 1; }
  echo "✓ MCP proxy $MCP_PROXY bound to clinical-agent (CLINIC_FHIR_MCP_URL)"
}

# Re-issue the agent's per-agent LLM proxy key. Needed after ANY change to the provider's auth (old keys die), and
# only safe once a build/deploy has finished: deleting the model config while a release renders leaves the pod
# pointing at a deleted env secret (CreateContainerConfigError). The final no-op PUT re-renders and redeploys.
agentkey() {
  local a=clinical-agent mc body="$TMP/mc.json"
  mc="$(api "/orgs/{org}/projects/$PROJECT/agents/$a/model-configs" | json "d['configs'][0]['uuid'] if d['configs'] else ''")"
  [ -n "$mc" ] && api -X DELETE "/orgs/{org}/projects/$PROJECT/agents/$a/model-configs/$mc" >/dev/null
  printf '%s' '{"name":"clinical-agent-llm-config","type":"llm","envMappings":{"default":{"providerName":"'"$PROVIDER"'"}},"environmentVariables":[{"key":"url","name":"BAL_CONFIG_VAR_LLMURL"},{"key":"apikey","name":"BAL_CONFIG_VAR_LLMAPIKEY"}]}' > "$body"
  mc="$(api -X POST "/orgs/{org}/projects/$PROJECT/agents/$a/model-configs" --input "$body" | json "d['uuid']")"
  sleep 20
  printf '%s' '{"envMappings":{"default":{"providerName":"'"$PROVIDER"'"}}}' > "$body"
  api -X PUT "/orgs/{org}/projects/$PROJECT/agents/$a/model-configs/$mc" --input "$body" >/dev/null
  echo "✓ $a: LLM proxy key re-issued and agent redeployed"
}

# Phase 4: guardrails on the clinical agent's own LLM route (model config). Takes effect on the gateway without
# rebuilding or redeploying the agent. Extra args go to guardrails_plan.py (--token-limit 5000/1m, --log-payload).
guardrails() {
  kubectl --context "$CTX" -n clinic exec -i deploy/fhir-mcp -- python - > "$TMP/names.json" <<'NAMES_END'
import json, urllib.request
b = json.load(urllib.request.urlopen("http://hapi-fhir.clinic.svc.cluster.local:8080/fhir/Patient?_count=500&_elements=name"))
names = {x for e in b.get("entry", []) for n in e["resource"].get("name", [])
         for x in [n.get("family")] + n.get("given", []) if x}
print(json.dumps(sorted(names)))
NAMES_END
  python3 infra/amp/guardrails_plan.py infra/amp/clinic-agent-guardrails.json "$TMP/names.json" "$PROVIDER" "$@" > "$TMP/gr.json"
  local cfg
  cfg="$(api "/orgs/{org}/projects/$PROJECT/agents/clinical-agent/model-configs" | json "[c['uuid'] for c in d['configs'] if c['type']=='llm'][0]")"
  api -X PUT "/orgs/{org}/projects/$PROJECT/agents/clinical-agent/model-configs/$cfg" --input "$TMP/gr.json" >/dev/null
  api "/orgs/{org}/projects/$PROJECT/agents/clinical-agent/model-configs/$cfg" \
    | json "', '.join(p['name'] for p in d['envMappings']['default']['configuration']['policies'])" \
    | sed 's/^/✓ clinical-agent LLM guardrails: /'
}

# Agent environment: the OpenRouter model, and (Act 5) the agent's ThunderID client secret as a SENSITIVE value
# (Agent Manager stores it in its KV store and syncs it as a secret). PUT replaces all user-managed env vars.
agentenv() {
  python3 - > "$TMP/env.json" <<'ENV_END'
import json
env = dict(l.strip().split("=", 1) for l in open(".env") if "=" in l and not l.startswith("#"))
print(json.dumps({"environmentName": "default", "env": [
    {"key": "BAL_CONFIG_VAR_LLMMODEL", "value": env["OPENROUTER_MODEL"]},
    {"key": "BAL_CONFIG_VAR_OBOCLIENTSECRET", "value": env["CLINIC_AGENT_OBO_SECRET"], "isSensitive": True}]}))
ENV_END
  api -X PUT "/orgs/{org}/projects/$PROJECT/agents/clinical-agent/configurations" --input "$TMP/env.json" >/dev/null
  echo "✓ clinical-agent env: LLM model, ThunderID client secret (sensitive)"
}

# Act 6: rule-based evaluation monitor (clinic-monitor.json). Continuous "clinic-session-checks" (every 5 min);
# "--past N" (re)creates the one-off "clinic-last-session" over the last N minutes, which runs at once.
monitors() {
  local base="/orgs/{org}/projects/$PROJECT/agents/clinical-agent/monitors" past="" body
  [ "${1:-}" = "--past" ] && past="${2:?minutes}"
  if [ -z "$past" ]; then
    body="$(python3 infra/amp/monitor_plan.py future)"
    if api "$base/clinic-session-checks" >/dev/null 2>&1; then
      echo "$body" | python3 -c "import sys,json;b=json.load(sys.stdin);print(json.dumps({k:b[k] for k in ('displayName','evaluators','intervalMinutes','samplingRate')}))" > "$TMP/mon.json"
      api -X PATCH "$base/clinic-session-checks" --input "$TMP/mon.json" >/dev/null
    else
      echo "$body" > "$TMP/mon.json"; api -X POST "$base" --input "$TMP/mon.json" >/dev/null
    fi
    echo "✓ monitor clinic-session-checks: rule-based, every 5 min"
  else
    api -X DELETE "$base/clinic-last-session" >/dev/null 2>&1 || true
    python3 infra/amp/monitor_plan.py past "$past" > "$TMP/mon.json"
    api -X POST "$base" --input "$TMP/mon.json" >/dev/null
    echo "✓ monitor clinic-last-session: last $past min of traces, running now"
  fi
}

case "${1:-all}" in
  login) login ;;
  project) login; project ;;
  provider) login; provider ;;
  gitsecret) login; gitsecret ;;
  agent) login; agent ;;
  agentkey) login; agentkey ;;
  mcp) login; mcp ;;
  settings) login; settings ;;
  guardrails) shift; login; guardrails "$@" ;;
  agentenv) login; agentenv ;;
  monitors) shift; login; monitors "$@" ;;
  all) login; project; provider; agent; agentenv; mcp; settings; guardrails ;;  # monitors: see RUNBOOK (eval runs blocked, Phase 6)
  *) echo "usage: $0 [login|project|provider|gitsecret|agent|agentkey|mcp|settings|guardrails|agentenv|monitors|all]"; exit 2 ;;
esac
