// Clinic FHIR facade: the only clinic API the browser (and later the agent's OBO call) talks to.
// Every data call needs a ThunderID access token for the clinic API audience; scopes are checked per resource.
//   GET /patients            patients:read   Act 1 patient list (synthetic Synthea cohort in HAPI)
//   POST /agent/chat         patients:read   Act 2: ask the clinical agent (AMP). The agent's AMP API key stays here,
//                                            never in the browser. (Phase 5: the clinician's OBO token is added here.)
//   (Phase 5) POST /notes    notes:draft     draft clinical note, OBO token only
// HAPI is in-cluster only; this service never exposes it directly. Synthetic data only.
import ballerina/http;
import ballerina/jwt;
import ballerina/log;

configurable int port = 8080;
configurable string hapiUrl = "http://hapi-fhir:8080/fhir";
configurable string issuer = "http://idp.clinic.localhost:8080";
configurable string audience = "http://clinic.localhost/api";
configurable string jwksUrl = "http://thunderid-service:8090/oauth2/jwks";
// The clinical agent's endpoint on AMP's agent gateway, in-cluster (same route as http://default-default.am-gateway.localhost:19080).
configurable string agentUrl = "http://gateway-default.openchoreo-data-plane.svc.cluster.local:19080";
configurable string agentHost = "default-default.am-gateway.localhost";
configurable string agentApiKey = "";   // BAL_CONFIG_VAR_AGENTAPIKEY from secret clinic-agent-key
configurable string[] allowedOrigins = ["http://localhost:5175", "http://clinic.localhost:8080"];

const PNR_SYSTEM = "http://electronichealth.se/identifier/personnummer";
const MRN_SYSTEM = "http://clinic.example/mrn";

final http:Client hapi = check new (hapiUrl, timeout = 30);

final http:Client agent = check new (agentUrl, timeout = 150, httpVersion = http:HTTP_1_1);

final http:JwtValidatorConfig & readonly jwtValidator = {
    issuer,
    audience,
    signatureConfig: {jwksConfig: {url: jwksUrl}},
    scopeKey: "scope"
};

// Only the Patient fields the list needs. Plain records instead of ballerinax/health.fhir.r4.parser:
// parser 7.1.1 / clients.fhir 3.0.6 pin data.csv 0.8.2, which breaks every build once Dependencies.toml exists.
type HumanName record {string family?; string[] given?;};
type Identifier record {string system?; string value?;};
type FhirPatient record {
    string id;
    HumanName[] name = [];
    string gender?;
    string birthDate?;
    Identifier[] identifier = [];
};
type BundleEntry record {json 'resource;};
type Bundle record {BundleEntry[] entry = [];};

public type AgentQuestion record {|
    string message;
    string sessionId?;
    string patientId?;   // the selected patient's FHIR id; the agent reads that patient instead of searching by name
|};

public type AgentAnswer record {|
    string reply;
|};

public type PatientSummary record {|
    string id;
    string name;
    string? gender;
    string? birthDate;
    string? mrn;
    string? personnummer;
|};

@http:ServiceConfig {
    cors: {allowOrigins: allowedOrigins, allowHeaders: ["Authorization", "Content-Type"], allowMethods: ["GET", "POST"], maxAge: 600}
}
service / on new http:Listener(port) {

    resource function get health() returns map<string> => {status: "ok"};

    @http:ResourceConfig {auth: [{jwtValidatorConfig: jwtValidator, scopes: ["patients:read"]}]}
    resource function get patients(string? name = (), int count = 50) returns PatientSummary[]|http:InternalServerError {
        do {
            string path = string `/Patient?_count=${count}&_sort=family&_elements=id,name,gender,birthDate,identifier`;
            if name is string && name.trim() != "" {
                path += "&name=" + name.trim();
            }
            Bundle bundle = check hapi->get(path);
            FhirPatient[] found = [];
            foreach BundleEntry entry in bundle.entry {
                found.push(check entry.'resource.cloneWithType(FhirPatient));
            }
            // Sort on the displayed (first) name. HAPI's _sort=family also matches maiden names.
            return from FhirPatient p in found
                let string family = p.name.length() > 0 ? p.name[0].family ?: "" : ""
                order by family ascending
                select summarize(p);
        } on fail error e {
            log:printError("patient search failed", 'error = e);
            return {body: {message: "patient search failed"}};
        }
    }

    @http:ResourceConfig {auth: [{jwtValidatorConfig: jwtValidator, scopes: ["patients:read"]}]}
    resource function post agent/chat(@http:Header string authorization, AgentQuestion q)
            returns AgentAnswer|http:InternalServerError {
        do {
            return check askAgent(q, check subjectOf(authorization));
        } on fail error e {
            log:printError("agent call failed", 'error = e);
            return {body: {message: "The clinical assistant is not available right now."}};
        }
    }
}

// The JWT was already validated by the listener; only its subject is read here.
isolated function subjectOf(string authorization) returns string|error {
    string token = authorization.startsWith("Bearer ") ? authorization.substring(7) : authorization;
    [jwt:Header, jwt:Payload] [_, payload] = check jwt:decode(token);
    return payload.sub ?: "unknown";
}

isolated function askAgent(AgentQuestion q, string user) returns AgentAnswer|error {
    // One conversation per clinician and SPA session; never shared between users.
    string sessionId = user + ":" + (q.sessionId ?: "default");
    map<json> payload = {message: q.message, sessionId};
    string? pid = q.patientId;
    if pid is string {
        payload["patientId"] = pid;
    }
    http:Response res = check agent->post("/clinical-agent/chat", payload,
        {"Host": agentHost, "X-API-Key": agentApiKey});
    json body = check res.getJsonPayload();
    if res.statusCode >= 300 {
        return error(string `agent returned ${res.statusCode}`);
    }
    return check body.cloneWithType();
}

function summarize(FhirPatient p) returns PatientSummary {
    string name = "";
    if p.name.length() > 0 {
        HumanName n = p.name[0];
        string[] parts = [...(n.given ?: [])];
        string? family = n.family;
        if family is string {
            parts.push(family);
        }
        name = string:'join(" ", ...parts);
    }
    string? mrn = ();
    string? pnr = ();
    foreach Identifier id in p.identifier {
        if id.system == MRN_SYSTEM {
            mrn = id.value;
        } else if id.system == PNR_SYSTEM {
            pnr = id.value;
        }
    }
    return {id: p.id, name, gender: p.gender, birthDate: p.birthDate, mrn, personnummer: pnr};
}
