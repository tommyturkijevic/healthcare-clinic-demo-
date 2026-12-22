#!/usr/bin/env python3
"""Add a Skatteverket TEST personnummer and a readable clinic MRN to every Synthea patient. Synthetic data only.
Reads output/fhir/*.json, writes output/fhir-overlay/*.json and output/cohort.csv (name, MRN, personnummer)."""
import csv, datetime as dt, json, pathlib, random

HERE = pathlib.Path(__file__).parent
SRC, DST = HERE / "output" / "fhir", HERE / "output" / "fhir-overlay"
PNR_SYSTEM = "http://electronichealth.se/identifier/personnummer"
MRN_SYSTEM = "http://clinic.example/mrn"

tests = sorted(l.strip() for l in open(HERE / "skatteverket-testpersonnummer.txt") if len(l.strip()) == 12)
by_date: dict[str, list[str]] = {}
for n in tests:
    by_date.setdefault(n[:8], []).append(n)
dates = sorted(by_date)
rng = random.Random(20261222)
used: set[str] = set()

def pick(birth: str) -> tuple[str, str]:
    """Return (personnummer YYYYMMDD-NNNN, birthDate) with the same date if possible, else the nearest test date."""
    target = birth.replace("-", "")
    for d in sorted(dates, key=lambda d: abs((dt.date(int(d[:4]), int(d[4:6]), int(d[6:])) - dt.date(int(target[:4]), int(target[4:6]), int(target[6:]))).days)):
        free = [n for n in by_date[d] if n not in used]
        if free:
            n = rng.choice(free); used.add(n)
            return f"{n[:8]}-{n[8:]}", f"{d[:4]}-{d[4:6]}-{d[6:]}"
    raise SystemExit("ran out of test personnummer")

DST.mkdir(parents=True, exist_ok=True)
rows, moved = [], 0
patient_files = sorted(p for p in SRC.glob("*.json") if not p.name.startswith(("hospital", "practitioner")))
for i, path in enumerate(patient_files):
    bundle = json.loads(path.read_text())
    pat = next(e["resource"] for e in bundle["entry"] if e["resource"]["resourceType"] == "Patient")
    pnr, birth = pick(pat["birthDate"])
    if birth != pat["birthDate"]:
        moved += 1
        pat["birthDate"] = birth
    mrn = f"MRN-{100001 + i * 37:06d}"
    pat["identifier"] = [x for x in pat.get("identifier", []) if x.get("system") not in (PNR_SYSTEM, MRN_SYSTEM)] + [
        {"use": "official", "system": PNR_SYSTEM, "value": pnr,
         "type": {"text": "Personnummer (Skatteverket test number, synthetic)"}},
        {"use": "usual", "system": MRN_SYSTEM, "value": mrn,
         "type": {"coding": [{"system": "http://terminology.hl7.org/CodeSystem/v2-0203", "code": "MR"}], "text": "Clinic MRN"}},
    ]
    (DST / path.name).write_text(json.dumps(bundle))
    n = pat["name"][0]
    rows.append({"name": " ".join(n.get("given", []) + [n.get("family", "")]), "birthDate": birth, "mrn": mrn, "personnummer": pnr, "file": path.name})
for extra in SRC.glob("*.json"):
    if extra.name.startswith(("hospital", "practitioner")):
        (DST / extra.name).write_text(extra.read_text())
with open(HERE / "output" / "cohort.csv", "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=list(rows[0])); w.writeheader(); w.writerows(rows)
print(f"patients: {len(rows)}  birth dates moved to nearest test date: {moved}  -> {DST.relative_to(HERE)}, output/cohort.csv")
