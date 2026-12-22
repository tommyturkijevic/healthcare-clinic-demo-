"""Print an MCP server's tools/list as JSON (stdlib only; runs inside the fhir-mcp pod via kubectl exec -i ... python -).
Handles stateful streamable HTTP: initialize, keep Mcp-Session-Id, notifications/initialized, tools/list."""
import json, sys, urllib.request
URL = sys.argv[1]
sid = None
def call(body):
    global sid
    h = {"Content-Type": "application/json", "Accept": "application/json, text/event-stream"}
    if sid: h["Mcp-Session-Id"] = sid
    r = urllib.request.urlopen(urllib.request.Request(URL, json.dumps(body).encode(), h), timeout=30)
    sid = r.headers.get("Mcp-Session-Id") or sid
    raw = r.read().decode()
    if "id" not in body: return None
    if "text/event-stream" in r.headers.get("Content-Type", ""):
        raw = [l[5:].strip() for l in raw.splitlines() if l.startswith("data:")][-1]
    return json.loads(raw)
call({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "clinic-setup", "version": "1"}}})
call({"jsonrpc": "2.0", "method": "notifications/initialized"})
print(json.dumps(call({"jsonrpc": "2.0", "id": 2, "method": "tools/list"})["result"]["tools"]))
