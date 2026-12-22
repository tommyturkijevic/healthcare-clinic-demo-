#!/usr/bin/env bash
# Removes the draft notes the agent wrote (FHIR DocumentReferences tagged agent-draft), so a recording starts with an
# empty "Draft notes" card. Only those drafts are touched; synthetic data only.
set -euo pipefail
kubectl --context k3d-amp-local -n clinic exec -i deploy/fhir-mcp -- python - <<'PY_END'
import json, urllib.request
B = "http://hapi-fhir.clinic.svc.cluster.local:8080/fhir"
q = urllib.request.Request(B + "/DocumentReference?_tag=http://clinic.example/tags|agent-draft&_count=500", headers={"Cache-Control": "no-cache"})
ids = [e["resource"]["id"] for e in json.load(urllib.request.urlopen(q)).get("entry", [])]
for i in ids:
    urllib.request.urlopen(urllib.request.Request(B + "/DocumentReference/" + i, method="DELETE"))
print(f"✓ removed {len(ids)} draft note(s)")
PY_END
