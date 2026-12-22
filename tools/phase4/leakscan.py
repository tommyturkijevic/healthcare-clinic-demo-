#!/usr/bin/env python3
"""Scan what Agent Manager's gateway sent upstream (log-message payloads) for the cohort's identifiers.

usage: leakscan.py <gateway-log.txt> <sensitive.json>
The gateway log comes from `kubectl logs` of the gateway runtime while `setup.sh guardrails --log-payload` is on.
sensitive.json: {"name":[...], "identifier":[...], "address":[...], "telecom":[...], "birthDate":[...]} from HAPI.
Prints counts and the matched category, never the matched values (synthetic, but the habit matters).
"""
import json, re, sys

def payloads(path):
    for line in open(path, errors="replace"):
        if "chat/completions" not in line or '"payload' not in line or "clinical-a" not in line:
            continue
        try:
            outer = json.loads(line[line.index("{"):])
            yield json.loads(json.loads(outer["msg"])["payload"])
        except Exception:
            continue

def main():
    sens = json.load(open(sys.argv[2]))
    calls = list(payloads(sys.argv[1]))
    print(f"model calls captured: {len(calls)}")
    leaks = 0
    for i, p in enumerate(calls):
        text = json.dumps(p, ensure_ascii=False)
        found = {}
        for cat, values in sens.items():
            if cat == "name":
                hits = [v for v in values if re.search(r"(?<![\w])" + re.escape(v) + r"(?![\w])", text)]
            else:
                hits = [v for v in values if v in text]
            if hits:
                found[cat] = len(hits)
        roles = [m["role"] for m in p.get("messages", [])]
        tag = "OK " if not found else "LEAK"
        leaks += bool(found)
        ph = sorted(set(re.findall(r"\[(?:NAME|PNR|MRN|EMAIL)_[0-9a-f]{4}\]", text)))
        print(f"  {tag} call {i}: {len(roles)} messages, placeholders {len(ph)}, found {found or '-'}")
    print("RESULT:", "no cohort identifiers upstream" if leaks == 0 else f"{leaks} call(s) carried identifiers")
    sys.exit(1 if leaks else 0)

main()
