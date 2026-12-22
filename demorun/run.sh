#!/usr/bin/env bash
# Run the recorded demo walkthrough. Start your screen recording first, then run: demorun/run.sh
#   DEMO_SPEED=1.3 demorun/run.sh     slower (1 = normal, 0.7 = faster)
#   DEMO_SKIP_CONSOLE=1 demorun/run.sh  only the clinic app (Acts 1-2)
#   DEMO_WINDOW=maximized|fixed demorun/run.sh  (default: fullscreen)
#   DEMO_SCALE=2 demorun/run.sh        normal Mac size (default 1: pages laid out twice as wide)
#   DEMO_START_HOLD=0 demorun/run.sh   no still seconds on the title card (default 7)
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(cd .. && pwd)"
[ -d node_modules/playwright ] || npm install --silent
ok() { curl -sf -o /dev/null -m 5 "$1"; }
ok http://idp.clinic.localhost:8080/.well-known/openid-configuration || { echo "✗ ThunderID not reachable (infra/k8s/deploy.sh thunderid)"; exit 1; }
ok http://api.clinic.localhost:8080/health || { echo "✗ clinic API not reachable (infra/k8s/deploy.sh facade)"; exit 1; }
ok http://console.amp.localhost:8080 || { echo "✗ Agent Manager console not reachable"; exit 1; }
if ! ok http://localhost:5175/; then
  echo "… starting the clinic SPA on http://localhost:5175"
  (cd "$ROOT/spa/clinic-spa" && [ -d node_modules ] || npm install --silent)
  (cd "$ROOT/spa/clinic-spa" && nohup npx vite --host 127.0.0.1 > /tmp/clinic-spa.log 2>&1 &)
  for _ in $(seq 1 30); do ok http://localhost:5175/ && break; sleep 1; done
fi
echo "▶ demo starting (speed ${DEMO_SPEED:-1}, window ${DEMO_WINDOW:-fullscreen}); Chrome opens in 2 s"
sleep 2
"$ROOT/demorun/reset-notes.sh" >/dev/null 2>&1 || true   # each run starts with an empty Draft notes card
node demo.mjs || { echo "✗ demo stopped with an error (see above)"
  echo "… restoring the agent's guardrail policy (the demo changes it live in Act 4)"; "$ROOT/infra/amp/setup.sh" guardrails >/dev/null 2>&1; exit 1; }
