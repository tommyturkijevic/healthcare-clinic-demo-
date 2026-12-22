// Clinic FHIR facade: the only clinic API the browser (and later the agent's OBO call) talks to.
// Every data call needs a ThunderID access token for the clinic API audience; scopes are checked per resource.
//   GET /patients            patients:read   Act 1 patient list (synthetic Synthea cohort in HAPI)
//   (Phase 5) POST /notes    notes:draft     draft clinical note, OBO token only
// HAPI is in-cluster only; this service never exposes it directly. Synthetic data only.
import ballerina/http;
import ballerina/log;

configurable int port = 8080;
configurable string hapiUrl = "http://hapi-fhir:8080/fhir";
configurable string issuer = "http://idp.clinic.localhost:8080";
configurable string audience = "http://clinic.localhost/api";
configurable string jwksUrl = "http://thunderid-service:8090/oauth2/jwks";
configurable string[] allowedOrigins = ["http://localhost:5175", "http://clinic.localhost:8080"];

const PNR_SYSTEM = "http://electronichealth.se/identifier/personnummer";
const MRN_SYSTEM = "http://clinic.example/mrn";

final http:Client hapi = check new (hapiUrl, timeout = 30);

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

public type PatientSummary record {|
    string id;
    string name;
    string? gender;
    string? birthDate;
    string? mrn;
    string? personnummer;
|};

@http:ServiceConfig {
    cors: {allowOrigins: allowedOrigins, allowHeaders: ["Authorization", "Content-Type"], allowMethods: ["GET", "POST"]}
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
