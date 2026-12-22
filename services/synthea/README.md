# Synthetic cohort (Synthea v4.0.0 + Swedish test-identifier overlay)

**Synthetic data only. No real patients.**

- `generate.sh`: 50 adult patients, fixed seeds, FHIR R4 transaction bundles, 5 years of history.
- `overlay.py`: adds to every patient
  - a Swedish **personnummer** taken from Skatteverket's official *test* personnummer list (`skatteverket-testpersonnummer.txt`, 43,894 numbers that are never assigned to real people; open data from skatteverket.entryscape.net, vendored from `~/src/wso2/public-sector-demo` on 22 Dec 2026). The number's date matches the patient's birth date where possible; otherwise the birth date is moved to the nearest available test date.
  - a readable clinic **MRN** (`MRN-1xxxxx`, system `http://clinic.example/mrn`).
  These identifiers are what the Act 3 PII-masking guardrail must hide from the cloud LLM.
- `load.sh`: posts the hospital and practitioner bundles, then the patients, to HAPI (in-cluster, via a temporary port-forward).
