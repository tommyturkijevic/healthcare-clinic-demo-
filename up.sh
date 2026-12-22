#!/usr/bin/env bash
# Brings the healthcare clinic demo up after ./down.sh (or a reboot) and waits until every part answers.
# Safe to run at any time: whatever is already running is left as it is.
#
#   ./up.sh            start Colima + the k3d cluster, wait for Agent Manager, the clinic services and the agent,
#                      reset the agent's guardrail policy, start the clinic app on http://localhost:5175
#
# The agent-manager VM is shared with the public-sector (alvkulla) demo: its services start too.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
PROFILE=agent-manager
CLUSTER=amp-local
CTX=k3d-amp-local
SPA_PORT=5175
K() { kubectl --context "$CTX" "$@"; }
ok() { curl -s -o /dev/null --max-time 5 "$1"; }
code() { curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$1" || true; }
wait_for() {   # wait_for "what" seconds command...
  local what="$1" secs="$2"; shift 2
  for _ in $(seq 1 $((secs / 5))); do "$@" >/dev/null 2>&1 && { echo "✓ $what"; return 0; }; sleep 5; done
  echo "✗ $what: not ready after ${secs}s"; return 1
}

# 1. Colima VM (16 GB) and the k3d cluster inside it.
if colima status --profile "$PROFILE" >/dev/null 2>&1; then
  echo "✓ Colima $PROFILE already running"
else
  echo "… starting Colima $PROFILE (1-2 min)"
  colima start --profile "$PROFILE"
fi
docker context use "colima-$PROFILE" >/dev/null 2>&1 || true
if ! k3d cluster list "$CLUSTER" 2>/dev/null | grep -q '1/1'; then
  echo "… starting k3d cluster $CLUSTER"
  k3d cluster start "$CLUSTER"
fi
kubectl config use-context "$CTX" >/dev/null
wait_for "Kubernetes API" 180 K get nodes

# 2. Agent Manager (console, API, gateway). After a cold start its pods need a few minutes.
wait_for "Agent Manager API" 600 K -n wso2-amp rollout status deploy/amp-api --timeout=5s
wait_for "Agent Manager console (http://console.amp.localhost:8080)" 300 ok http://console.amp.localhost:8080/

# 3. The clinic: ThunderID, HAPI FHIR, FHIR MCP server, clinic API.
for d in thunderid-deployment hapi-fhir fhir-mcp fhir-facade; do
  wait_for "clinic/$d" 600 K -n clinic rollout status "deploy/$d" --timeout=5s
done
wait_for "ThunderID (http://idp.clinic.localhost:8080)" 120 ok http://idp.clinic.localhost:8080/oauth2/jwks
api_up() { case "$(code http://api.clinic.localhost:8080/notes)" in 400|401) return 0 ;; *) return 1 ;; esac; }   # answers, asks for a token
wait_for "clinic API (http://api.clinic.localhost:8080)" 120 api_up

# 4. The clinical agent (deployed by Agent Manager into its own namespace).
AGENT_NS="$(K get ns -l openchoreo.dev/project=clinic,openchoreo.dev/environment=default -o name | head -1 | cut -d/ -f2)"
agent_ready() { K -n "$AGENT_NS" get pods -l openchoreo.dev/component=clinical-agent \
  -o jsonpath='{.items[*].status.containerStatuses[0].ready}' | grep -q true; }
wait_for "clinical agent ($AGENT_NS)" 600 agent_ready

# 5. The agent's guardrails back to the committed policy (in case a demo run stopped during the live policy change).
"$ROOT/infra/amp/setup.sh" guardrails >/dev/null 2>&1 && echo "✓ agent guardrail policy reset" \
  || echo "… guardrail reset failed (run infra/amp/setup.sh guardrails by hand)"

# 6. The clinic app (Vite dev server).
if ok "http://localhost:$SPA_PORT/"; then
  echo "✓ clinic app already running"
else
  (cd "$ROOT/spa/clinic-spa" && { [ -d node_modules ] || npm install --silent; } \
    && nohup npx vite --host 127.0.0.1 --port "$SPA_PORT" > /tmp/clinic-spa.log 2>&1 &)
  wait_for "clinic app" 60 ok "http://localhost:$SPA_PORT/"
fi

cat <<EOF

Up. Open:
  clinic app       http://localhost:$SPA_PORT
  Agent Manager    http://console.amp.localhost:8080   (admin / admin)
  Run the demo:    demorun/run.sh        Shut down: ./down.sh
EOF
