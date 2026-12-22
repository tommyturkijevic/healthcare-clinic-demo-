# PORTS

_Started 2026-12-22. Runtime: everything in AMP's k3d cluster (Colima profile `agent-manager`), namespace `clinic`. See BUILD_PLAN.md section 0._

| Component | Where | Host port | Status |
|---|---|---|---|
| AMP / k3d `amp-local` (serverlb) | Colima `agent-manager` | 8080, 8443, 6550→6443, 10082, 11080, 11082→9200, 11085, 19080, 19443 | measured (`docker ps`) |
| alvkulla-edge (other project, DO NOT TOUCH) | docker | 5173, 5174, 5432, 8100, 9096 | measured |
| Clinic SPA (Vite dev) | native | **http://localhost:5175** | live |
| ThunderID 1.1.2 | pod, ns `clinic` (svc `thunderid-service:8090`) | **http://idp.clinic.localhost:8080** via AMP gateway-default HTTPRoute | live |
| HAPI FHIR | pod, ns `clinic` | none needed (8180 free on host for port-forward) | planned |
| FHIR MCP server | pod, ns `clinic` | none needed (8000 free) | planned |
| Clinical agent | pod, ns `clinic` | via ingress/port-forward (9095 free) | planned |
| FHIR facade | pod, ns `clinic` | via port-forward if needed (**9097**) | planned |
| Clinical agent (AMP) | AMP data plane | http://default-default.am-gateway.localhost:19080/clinical-agent (X-API-Key) | live |
| HAPI FHIR v9.0.0-1 | pod, ns `clinic` (svc `hapi-fhir:8080`) | in-cluster only; `services/synthea/load.sh` port-forwards to 18180 while loading | live |
| Clinic FHIR facade | pod, ns `clinic` (svc `fhir-facade:8080`) | **http://api.clinic.localhost:8080** via AMP gateway-default HTTPRoute (replaces the planned host port 9097) | live |
