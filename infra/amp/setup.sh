#!/usr/bin/env bash
# Agent Manager configuration for the clinic demo. Idempotent. Usage: infra/amp/setup.sh [login|project|provider|gitsecret|agent|agentkey|all]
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

case "${1:-all}" in
  login) login ;;
  project) login; project ;;
  provider) login; provider ;;
  gitsecret) login; gitsecret ;;
  agent) login; agent ;;
  agentkey) login; agentkey ;;
  all) login; project; provider; agent ;;
  *) echo "usage: $0 [login|project|provider|gitsecret|agent|agentkey|all]"; exit 2 ;;
esac
