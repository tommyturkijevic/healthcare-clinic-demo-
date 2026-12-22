#!/usr/bin/env bash
# Load output/fhir-overlay into HAPI (namespace clinic) through a temporary port-forward. Synthetic data only.
set -euo pipefail
cd "$(dirname "$0")"
CTX=k3d-amp-local; PORT=18180; DIR=output/fhir-overlay
[ -d "$DIR" ] || { echo "run generate.sh and overlay.py first"; exit 1; }
kubectl --context $CTX -n clinic port-forward svc/hapi-fhir $PORT:8080 >/dev/null 2>&1 & PF=$!
trap 'kill $PF 2>/dev/null' EXIT
for _ in $(seq 1 20); do curl -sf -o /dev/null http://localhost:$PORT/fhir/metadata && break; sleep 1; done
post() { curl -sf -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/fhir+json' --data-binary @"$1" http://localhost:$PORT/fhir; }
ok=0; fail=0
for f in "$DIR"/hospitalInformation*.json "$DIR"/practitionerInformation*.json; do
  [ -f "$f" ] && { [ "$(post "$f")" = 200 ] && ok=$((ok+1)) || { fail=$((fail+1)); echo "failed: $(basename "$f")"; }; }
done
for f in "$DIR"/*.json; do
  case "$(basename "$f")" in hospitalInformation*|practitionerInformation*) continue ;; esac
  [ "$(post "$f" || true)" = 200 ] && ok=$((ok+1)) || { fail=$((fail+1)); echo "failed: $(basename "$f")"; }
done
n=$(curl -s "http://localhost:$PORT/fhir/Patient?_summary=count" | python3 -c "import sys,json;print(json.load(sys.stdin)['total'])")
echo "bundles ok=$ok failed=$fail · Patients in HAPI: $n"
