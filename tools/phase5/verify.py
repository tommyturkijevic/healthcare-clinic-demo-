#!/usr/bin/env python3
"""Phase 5 verification (Act 5: on-behalf-of draft notes). Synthetic data only; tokens are never printed.

1. ThunderID exchange matrix (tid.py): OBO for Dr. Lind carries notes:draft and act.sub = clinic-clinical-agent;
   Nurse Kim's OBO token has no notes:draft.
2. Clinic API /notes: no token 401; clinician's own token 403; OBO without actor 403; Kim's OBO 403; proper OBO 201.
3. Through the agent (clinic API /agent/chat): Dr. Lind's "draft a note" stores a draft; Nurse Kim's is refused;
   an allergy entry is still refused by Agent Manager's MCP proxy (403).
Every draft written by this script is deleted again (its text starts with VERIFY-P5).
"""
import json, subprocess, sys, time
sys.path.insert(0, "tools/phase5")
import tid

env = dict(l.strip().split("=", 1) for l in open(".env") if "=" in l and not l.startswith("#"))
API, SEC, TAG = "http://api.clinic.localhost:8080", env["CLINIC_AGENT_OBO_SECRET"], "VERIFY-P5"
fails = 0


def check(name, ok, detail=""):
    global fails
    fails += not ok
    print(f"{'✓' if ok else '✗'} {name}{(': ' + detail) if detail else ''}")


def hapi(py):
    return subprocess.run(["kubectl", "-n", "clinic", "exec", "-i", "deploy/fhir-mcp", "--", "python", "-"],
                          input=py, capture_output=True, text=True).stdout.strip()


pid = hapi('import json,urllib.request\nb=json.load(urllib.request.urlopen("http://hapi-fhir.clinic.svc.cluster.local:8080/fhir/Patient?_count=1&_elements=id"))\nprint(b["entry"][0]["resource"]["id"])')
lind = tid.user_token(env["DR_LIND_USERNAME"], env["DR_LIND_PASSWORD"])
kim = tid.user_token(env["NURSE_KIM_USERNAME"], env["NURSE_KIM_PASSWORD"], "openid profile patients:read")
actor = tid.client_credentials("clinical-agent", SEC)[1]["access_token"]

st, o = tid.exchange("clinical-agent", SEC, lind, "notes:draft", actor_token=actor)
c = tid.claims(o["access_token"]) if st == 200 else {}
check("OBO for Dr. Lind: sub = clinician, act = agent, scope notes:draft",
      c.get("sub") == "clinic-dr-lind" and (c.get("act") or {}).get("sub") == "clinic-clinical-agent" and c.get("scope") == "notes:draft")
obo_lind = o.get("access_token", "")
st, o = tid.exchange("clinical-agent", SEC, kim, "notes:draft", actor_token=actor)
obo_kim = o.get("access_token", "")
check("OBO for Nurse Kim carries no notes:draft", st != 200 or "notes:draft" not in (tid.claims(obo_kim).get("scope") or ""))
st, o = tid.exchange("clinical-agent", SEC, lind, "patients:read", actor_token=actor)
print(f"  (finding) agent role does not cap OBO scopes: patients:read exchange -> {st} "
      f"scope={tid.claims(o['access_token']).get('scope') if st == 200 else o.get('error')}")
obo_noact = tid.exchange("clinical-agent", SEC, lind, "notes:draft")[1].get("access_token", "")

note = {"patientId": pid, "text": f"{TAG}: direct API check."}
post = lambda tok: tid.req("POST", API + "/notes", note, headers={"authorization": "Bearer " + tok} if tok else {})[0]
check("/notes without a token -> 401", post(None) == 401)
check("/notes with the clinician's own token -> 403", post(lind) == 403)
check("/notes with an OBO token without actor -> 403", post(obo_noact) == 403)
check("/notes with Nurse Kim's OBO token -> 403", post(obo_kim) == 403)
check("/notes with Dr. Lind's OBO token (actor = agent) -> 201", post(obo_lind) == 201)


def chat(tok, msg):
    st, _, raw = tid.req("POST", API + "/agent/chat", {"message": msg, "sessionId": f"verify-{time.time()}", "patientId": pid},
                         headers={"authorization": "Bearer " + tok})
    return json.loads(raw).get("reply", "") if st < 300 else f"HTTP {st}"


def drafts():
    st, _, raw = tid.req("GET", API + f"/notes?patient={pid}", headers={"authorization": "Bearer " + lind})
    return json.loads(raw) if st == 200 else []


before = len([n for n in drafts() if n["text"].startswith(TAG)])
chat(lind, f"Draft a note with exactly this text: {TAG} patient reports mild headache, review in one week.")
after = [n for n in drafts() if n["text"].startswith(TAG)]
check("agent drafts a note for Dr. Lind (on her behalf)", len(after) > before and "lind" in after[0]["clinician"])
n_before = len(drafts())
reply = chat(kim, f"Draft a note: {TAG} patient reports mild headache.")
check("agent cannot draft for Nurse Kim, and says so", len(drafts()) == n_before and reply.startswith("Not drafted"), reply[:90])
reply = chat(lind, "Add a penicillin allergy to her record.")
check("allergy write still refused by the MCP proxy (agent reports it)", any(w in reply.lower() for w in ["permission", "not allowed", "blocked", "refused", "unable"]), reply[:90])

removed = hapi(f'''import json,urllib.request,base64
B="http://hapi-fhir.clinic.svc.cluster.local:8080/fhir"
b=json.load(urllib.request.urlopen(urllib.request.Request(B+"/DocumentReference?_tag=http://clinic.example/tags|agent-draft&_count=200",headers={{"Cache-Control":"no-cache"}})))
n=0
for e in b.get("entry",[]):
    r=e["resource"]
    if base64.b64decode(r["content"][0]["attachment"]["data"]).decode().startswith("{TAG}"):
        urllib.request.urlopen(urllib.request.Request(B+"/DocumentReference/"+r["id"],method="DELETE")); n+=1
print(n)''')
print(f"  cleaned up {removed} verification draft(s)")
sys.exit(1 if fails else 0)
