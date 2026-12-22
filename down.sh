#!/usr/bin/env bash
# Shuts the healthcare clinic demo down and frees its memory. Nothing is deleted: patients, ThunderID, Agent Manager
# and all settings stay on disk, and `colima start --profile agent-manager` brings everything back.
#
#   ./down.sh          stop the clinic app (port 5175) and the agent-manager Colima VM
#   ./down.sh --app    stop only the clinic app's dev server, leave the cluster running
#
# The agent-manager VM is shared with the public-sector (alvkulla) demo: stopping it stops that demo too.
set -euo pipefail
PROFILE=agent-manager
SPA_PORT=5175

# 1. The clinic app's dev server (Vite on 5175, started by demorun/run.sh or by hand). Only that process is stopped.
pids="$(lsof -ti "tcp:$SPA_PORT" -sTCP:LISTEN 2>/dev/null || true)"
if [ -n "$pids" ]; then
  for pid in $pids; do
    if ps -o command= -p "$pid" | grep -q -E 'vite|node'; then
      kill "$pid" && echo "✓ clinic app stopped (port $SPA_PORT, pid $pid)"
    else
      echo "… port $SPA_PORT is used by something else (pid $pid): left alone"
    fi
  done
else
  echo "✓ clinic app not running"
fi
[ "${1:-}" = "--app" ] && exit 0

# 2. The Colima VM with the k3d cluster: Agent Manager, the agent, ThunderID, HAPI FHIR, FHIR MCP, the clinic API.
if ! command -v colima >/dev/null; then echo "✗ colima not found"; exit 1; fi
if colima status --profile "$PROFILE" >/dev/null 2>&1; then
  echo "… stopping Colima profile $PROFILE (all demo services; takes up to a minute)"
  colima stop --profile "$PROFILE"
  echo "✓ Colima $PROFILE stopped: its memory is free again"
else
  echo "✓ Colima $PROFILE already stopped"
fi
colima list
echo "Start again: colima start --profile $PROFILE  (pods come back by themselves in a few minutes), then demorun/run.sh"
