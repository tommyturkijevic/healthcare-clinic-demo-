"""Helpers for setup.sh mcp: build the MCP proxy body and scope files from the live tools/list, and plan roles.
  mcp_plan.py proxy <env_uuid> <tmp>   -> tmp/proxy.json, tmp/scope-<action>.json (fails if any tool is unmapped)
  mcp_plan.py roles <project> <tmp>    -> tmp/role-<name>.json; prints "<role> <role-id|-> <agentId> <agent>" lines"""
import json, sys

PROXY = "clinic-fhir"
acc = json.load(open("infra/amp/clinic-fhir-mcp-access.json"))
mode, arg, tmp = sys.argv[1:4]

if mode == "proxy":
    tools = json.load(open(f"{tmp}/tools.json"))
    proxy = json.load(open("infra/amp/clinic-fhir-mcp-proxy.json"))
    ep = proxy["endpoints"][0]
    ep["environments"] = [{"environmentUuid": arg}]
    ep["capabilities"] = {"tools": [{k: t[k] for k in ("name", "description", "inputSchema")} for t in tools]}
    json.dump(proxy, open(f"{tmp}/proxy.json", "w"))
    names = [t["name"] for t in tools]
    mapped = [t for s in acc["scopes"].values() for t in s["tools"]]
    unmapped = sorted(set(names) - set(mapped))
    dup = sorted({t for t in mapped if mapped.count(t) > 1})
    if unmapped or dup:
        sys.exit(f"✗ every tool must be in exactly one scope (unmapped tools are default-permit). unmapped={unmapped} duplicated={dup}")
    for a, s in acc["scopes"].items():
        json.dump({"action": a, "description": s["description"], "tools": [t for t in s["tools"] if t in names]},
                  open(f"{tmp}/scope-{a}.json", "w"))
elif mode == "roles":
    agents = {a["agentName"]: a["thunderAgentId"] for a in json.load(open(f"{tmp}/agents.json"))["agents"]
              if a.get("projectName") == arg}
    roles = {r["name"]: r["id"] for r in json.load(open(f"{tmp}/roles.json")).get("roles", [])}
    for name, r in acc["roles"].items():
        json.dump({"name": name, "description": r["description"], "scopes": [f"{PROXY}:{a}" for a in r["actions"]]},
                  open(f"{tmp}/role-{name}.json", "w"))
        print(name, roles.get(name, "-"), agents[r["agent"]], r["agent"])
