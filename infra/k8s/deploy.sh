#!/usr/bin/env bash
# Clinic workloads in AMP's k3d cluster (namespace clinic). Idempotent.
#   infra/k8s/deploy.sh [all|thunderid|hapi|fhirmcp|facade|agentnet|status]
# agentnet touches only the clinic agent's own Agent Manager namespace (label openchoreo.dev/project=clinic).
# Never touches other namespaces (alvkulla shares this cluster).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
CTX=k3d-amp-local
NS=clinic
K="kubectl --context $CTX"
THUNDERID_CHART=oci://ghcr.io/thunder-id/helm-charts/thunderid
THUNDERID_VERSION=1.1.2
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

envval() { grep -E "^$1=" "$ROOT/.env" | head -1 | cut -d= -f2-; }

render() { # render <template> <out>: fill {{KEYS}} from .env; fail on missing keys
  python3 - "$1" "$2" <<'PY'
import re, sys
env = dict(l.strip().split("=", 1) for l in open(".env") if "=" in l and not l.startswith("#"))
t = open(sys.argv[1]).read()
missing = sorted({k for k in re.findall(r"\{\{([A-Z_]+)\}\}", t) if not env.get(k)})
if missing: sys.exit(f"missing in .env: {missing}")
open(sys.argv[2], "w").write(re.sub(r"\{\{([A-Z_]+)\}\}", lambda m: env[m.group(1)], t))
PY
}

namespace() { $K apply -f infra/k8s/clinic/namespace.yaml >/dev/null; echo "✓ namespace $NS"; }

thunderid() {
  namespace
  # Admin password and bootstrap (contains synthetic users' passwords) come from .env, never from git.
  $K -n $NS create secret generic thunderid-admin --from-literal=password="$(envval THUNDERID_ADMIN_PASSWORD)" \
    --dry-run=client -o yaml | $K apply -f - >/dev/null
  render infra/thunderid/clinic-resources.yaml.tmpl "$TMP/50-clinic.yaml"
  $K -n $NS create configmap thunderid-clinic-bootstrap --from-file=50-clinic.yaml="$TMP/50-clinic.yaml" \
    --dry-run=client -o yaml | $K apply -f - >/dev/null
  helm --kube-context $CTX upgrade --install thunderid "$THUNDERID_CHART" --version "$THUNDERID_VERSION" \
    -n $NS -f infra/k8s/clinic/thunderid-values.yaml --wait --timeout 10m >/dev/null
  $K apply -f infra/k8s/clinic/thunderid-httproute.yaml >/dev/null
  for _ in $(seq 1 30); do
    curl -sf -o /dev/null http://idp.clinic.localhost:8080/.well-known/openid-configuration && { echo "✓ ThunderID $THUNDERID_VERSION: http://idp.clinic.localhost:8080/console"; return; }
    sleep 2
  done
  echo "✗ ThunderID not reachable on http://idp.clinic.localhost:8080"; return 1
}

hapi() {
  namespace
  $K apply -f infra/k8s/clinic/hapi.yaml >/dev/null
  $K -n $NS rollout status deploy/hapi-fhir --timeout=10m >/dev/null
  echo "✓ HAPI FHIR R4: http://hapi-fhir.$NS.svc:8080/fhir (in-cluster only)"
}

# Build an image in the agent-manager VM and import it into k3d (no registry round-trip).
image() { # image <name:tag> <context-dir>
  DOCKER_CONTEXT=colima-agent-manager docker build -q -t "$1" "$2" >/dev/null 2>&1 || { DOCKER_CONTEXT=colima-agent-manager docker build -t "$1" "$2" 2>&1 | grep -E "ERROR|error" ; return 1; }
  k3d image import "$1" -c amp-local >/dev/null 2>&1
}

facade() {
  namespace
  image clinic/fhir-facade:dev services/fhir-facade
  local key; key="$(grep -E '^CLINICAL_AGENT_API_KEY=' .env | cut -d= -f2-)"
  [ -n "$key" ] || { echo "✗ CLINICAL_AGENT_API_KEY missing in .env (infra/amp/setup.sh)"; return 1; }
  $K -n $NS create secret generic clinic-agent-key --from-literal=apiKey="$key" --dry-run=client -o yaml | $K apply -f - >/dev/null
  $K apply -f infra/k8s/clinic/fhir-facade.yaml >/dev/null
  $K -n $NS rollout restart deploy/fhir-facade >/dev/null
  $K -n $NS rollout status deploy/fhir-facade --timeout=5m >/dev/null
  echo "✓ FHIR facade: http://api.clinic.localhost:8080 (ThunderID JWT required)"
}

fhirmcp() {
  namespace
  $K apply -f infra/k8s/clinic/fhir-mcp.yaml >/dev/null
  $K -n $NS rollout status deploy/fhir-mcp --timeout=5m >/dev/null
  echo "✓ FHIR MCP: http://fhir-mcp.$NS.svc.cluster.local:8000/mcp (in-cluster; agents go through the AMP MCP proxy)"
}

status() { $K -n $NS get pods,svc,httproute; }

# Act 5: egress from the clinical agent to the clinic API (one additive NetworkPolicy in the agent's namespace).
agentnet() {
  local ns; ns="$($K get ns -l openchoreo.dev/project=clinic,openchoreo.dev/environment=default -o name | head -1 | cut -d/ -f2)"
  [ -n "$ns" ] || { echo "✗ no Agent Manager namespace for project clinic yet (create the agent first)"; return 1; }
  sed "s/__AGENT_NS__/$ns/" infra/k8s/clinic/agent-egress.yaml.tmpl | $K apply -f - >/dev/null
  echo "✓ clinical agent ($ns) may call the clinic API (port 8080)"
}

case "${1:-all}" in
  all) thunderid; hapi; fhirmcp; facade ;;
  fhirmcp) fhirmcp ;;
  facade) facade ;;
  agentnet) agentnet ;;
  hapi) hapi ;;
  thunderid) thunderid ;;
  status) status ;;
  *) sed -n '2,4p' "$0"; exit 2 ;;
esac
