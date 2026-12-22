#!/usr/bin/env bash
# Generate the synthetic cohort with Synthea v4.0.0 (JDK 17+). SYNTHETIC DATA ONLY.
#   services/synthea/generate.sh            -> output/fhir/*.json (FHIR R4 transaction bundles)
set -euo pipefail
cd "$(dirname "$0")"
JAR=bin/synthea-with-dependencies.jar
[ -f "$JAR" ] || { mkdir -p bin; gh release download v4.0.0 -R synthetichealth/synthea -p synthea-with-dependencies.jar -D bin; }
rm -rf output
# Fixed seeds = the same 50 patients every time. 5 years of history keeps bundles small enough to load quickly.
# Adults 18-90 (a clinic cohort). Only FHIR R4 export; hospital/practitioner bundles are loaded first.
java -jar "$JAR" -s 20261222 -cs 20261222 -p 50 -a 18-90 \
  --exporter.baseDirectory=./output \
  --exporter.years_of_history=5 \
  --exporter.fhir.export=true \
  --exporter.fhir.transaction_bundle=true \
  --exporter.hospital.fhir.export=true \
  --exporter.practitioner.fhir.export=true \
  --exporter.csv.export=false --exporter.text.export=false --exporter.ccda.export=false \
  --exporter.fhir_stu3.export=false --exporter.fhir_dstu2.export=false \
  --generate.only_alive_patients=true \
  --generate.append_numbers_to_person_names=false \
  Massachusetts > output.log 2>&1 || { tail -20 output.log; exit 1; }
ls output/fhir | wc -l | xargs echo "bundles:"
du -sh output/fhir | cut -f1 | xargs echo "size:"
