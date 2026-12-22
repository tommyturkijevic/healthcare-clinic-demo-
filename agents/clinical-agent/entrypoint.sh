#!/bin/sh
# Turns the trace settings AMP injects (AMP_OTEL_ENDPOINT, AMP_AGENT_API_KEY) into Ballerina module config for
# ballerinax/amp (OTLP over HTTP/protobuf). Without them (e.g. a local run), tracing stays off.
if [ -n "$AMP_OTEL_ENDPOINT" ]; then
  BAL_CONFIG_DATA=$(printf '[ballerina.observe]\ntracingEnabled = true\ntracingProvider = "amp"\n\n[ballerinax.amp]\notelEndpoint = "%s"\napiKey = "%s"\nserviceName = "clinical-agent"\n' \
    "$AMP_OTEL_ENDPOINT" "$AMP_AGENT_API_KEY")
  export BAL_CONFIG_DATA
fi
exec java -jar /app/app.jar
