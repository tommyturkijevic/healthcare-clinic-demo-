#!/usr/bin/env python3
"""Build the PUT body for the clinical agent's model config (Phase 4 guardrails).

usage: guardrails_plan.py <guardrails.json> <names.json> <provider> [--token-limit N/DURATION] [--block-extra REGEX] [--log-payload]
names.json: a JSON list of the synthetic cohort's given and family names (from HAPI). The NAME entity masks exactly
those names in the clinician's message: a demo stand-in for name recognition (NER), which a regex cannot do.
--log-payload appends log-message (request payload) so the gateway log shows what leaves for OpenRouter (verification
only: synthetic data, never on by default).
"""
import json, re, sys

def go_escape(s):
    return re.sub(r"([\\.^$|?*+()\[\]{}])", r"\\\1", s)

def main():
    a = sys.argv[1:]
    spec, names, provider = json.load(open(a[0])), json.load(open(a[1])), a[2]
    if not names:
        sys.exit("no names: is the cohort loaded in HAPI?")
    alts = []
    for n in sorted(set(names), key=lambda x: (-len(x), x)):   # longest first: "Marco Antonio" before "Marco"
        alts.append((r"\b" if n[0].isascii() else "") + go_escape(n) + r"\b")
    name_regex = "(?:" + "|".join(alts) + ")"
    re.compile(name_regex)
    policies = json.loads(json.dumps(spec["policies"]).replace("__NAME_REGEX__", name_regex.replace("\\", "\\\\")))
    if "--token-limit" in a:
        count, duration = a[a.index("--token-limit") + 1].split("/")
        for p in policies:
            if p["name"] == "token-based-ratelimit":
                p["paths"][0]["params"]["totalTokenLimits"] = [{"count": int(count), "duration": duration}]
    if "--block-extra" in a:   # demo Act 4: a policy change on the live route (an extra blocked pattern)
        extra = a[a.index("--block-extra") + 1]
        re.compile(extra)
        for p in policies:
            if p["name"] == "regex-guardrail":
                req = p["paths"][0]["params"]["request"]
                req["regex"] = req["regex"] + "|(?i:" + extra + ")"
    if "--log-payload" in a:
        policies.append({"name": "log-message", "version": "v1.0.3", "paths": [{"path": "/chat/completions",
                         "methods": ["POST"], "params": {"request": {"payload": True, "headers": False}}}]})
    for p in policies:
        if "__NAME_REGEX__" in json.dumps(p):
            sys.exit("name regex not filled")
    print(json.dumps({"envMappings": {"default": {"providerName": provider, "configuration": {"policies": policies}}}}))

main()
