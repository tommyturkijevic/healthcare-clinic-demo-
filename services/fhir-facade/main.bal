// Clinic FHIR facade: the only clinic API the browser (and later the agent's OBO call) talks to.
// Every data call needs a ThunderID access token for the clinic API audience; scopes are checked per resource.
//   GET /patients            patients:read   Act 1 patient list (synthetic Synthea cohort in HAPI)
//   POST /agent/chat         patients:read   Act 2: ask the clinical agent (AMP). The agent's AMP API key stays here,
//                                            never in the browser. (Phase 5: the clinician's OBO token is added here.)
//   POST /notes              notes:draft     Act 5: DRAFT clinical note, ONLY with a ThunderID OBO token in which the
//                                            clinical agent acts for the clinician (act.sub = the agent). Stored in
//                                            HAPI as a preliminary DocumentReference attributed to both.
//   GET /notes?patient=      patients:read   the drafts for one patient (SPA)
// HAPI is in-cluster only; this service never exposes it directly. Synthetic data only.
import ballerina/http;
import ballerina/jwt;
import ballerina/log;
import ballerina/lang.array;
import ballerina/time;

configurable int port = 8080;
configurable string hapiUrl = "http://hapi-fhir:8080/fhir";
configurable string issuer = "http://idp.clinic.localhost:8080";
configurable string audience = "http://clinic.localhost/api";
configurable string jwksUrl = "http://thunderid-service:8090/oauth2/jwks";
// The clinical agent's endpoint on AMP's agent gateway, in-cluster (same route as http://default-default.am-gateway.localhost:19080).
configurable string agentUrl = "http://gateway-default.openchoreo-data-plane.svc.cluster.local:19080";
configurable string agentHost = "default-default.am-gateway.localhost";
configurable string agentApiKey = "";   // BAL_CONFIG_VAR_AGENTAPIKEY from secret clinic-agent-key
// RFC 8693 actor allowed to draft notes: the clinical agent's ThunderID agent id. ThunderID lets any agent exchange
// any user's token (public-sector-demo finding), and in 1.1.2 the agent's role does not cap the exchanged scopes, so
// the API pins the actor itself.
configurable string noteActor = "clinic-clinical-agent";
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

    @http:ResourceConfig {auth: [{jwtValidatorConfig: jwtValidator, scopes: ["notes:draft"]}]}
    resource function post notes(@http:Header string? authorization, DraftNoteRequest req)
            returns DraftNote|http:Forbidden|http:BadRequest|http:InternalServerError {
        Delegation|error d = delegationOf(authorization ?: "");
        if d is error {
            return <http:Forbidden>{body: {message: d.message()}};
        }
        if !req.patientId.matches(re `[A-Za-z0-9\-.]{1,64}`) || req.text.trim().length() == 0 || req.text.length() > 4000 {
            return <http:BadRequest>{body: {message: "patientId must be a FHIR id; text 1-4000 characters"}};
        }
        do {
            json doc = draftDocument(req, d);
            http:Response res = check hapi->post("/DocumentReference", doc, {"Content-Type": "application/fhir+json"});
            json created = check res.getJsonPayload();
            if res.statusCode >= 300 {
                fail error(string `HAPI ${res.statusCode}`);
            }
            log:printInfo("draft note written", noteId = check created.id, clinician = d.username, actor = d.actor);
            return check toNote(created);
        } on fail error e {
            log:printError("draft note failed", 'error = e);
            return <http:InternalServerError>{body: {message: "could not store the draft note"}};
        }
    }

    @http:ResourceConfig {auth: [{jwtValidatorConfig: jwtValidator, scopes: ["patients:read"]}]}
    resource function get notes(string patient) returns DraftNote[]|http:BadRequest|http:InternalServerError {
        if !patient.matches(re `[A-Za-z0-9\-.]{1,64}`) {
            return <http:BadRequest>{body: {message: "patient must be a FHIR id"}};
        }
        do {
            // no-cache: HAPI reuses identical search results for 60 s, which would hide a draft just written.
            json bundle = check hapi->get(string `/DocumentReference?subject=Patient/${patient}&_tag=${NOTE_TAG_SYSTEM}|${NOTE_TAG}&_sort=-date&_count=20`,
                {"Cache-Control": "no-cache"});
            json[] entries = bundle.entry is json[] ? <json[]>check bundle.entry : [];
            return from json e in entries select check toNote(check e.'resource);
        } on fail error e {
            log:printError("note list failed", 'error = e);
            return <http:InternalServerError>{body: {message: "could not list notes"}};
        }
    }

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
            return check askAgent(q, check subjectOf(authorization), bearerOf(authorization));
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

// The clinician's own access token travels in X-User-Token (Agent Manager's gateway consumes Authorization): the agent
// uses it only as the subject_token of an RFC 8693 exchange (Act 5), never to call anything itself.
isolated function askAgent(AgentQuestion q, string user, string userToken) returns AgentAnswer|error {
    // One conversation per clinician and SPA session; never shared between users.
    string sessionId = user + ":" + (q.sessionId ?: "default");
    map<json> payload = {message: q.message, sessionId};
    string? pid = q.patientId;
    if pid is string {
        payload["patientId"] = pid;
    }
    http:Response res = check agent->post("/clinical-agent/chat", payload,
        {"Host": agentHost, "X-API-Key": agentApiKey, "X-User-Token": userToken});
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

isolated function bearerOf(string authorization) returns string =>
    authorization.startsWith("Bearer ") ? authorization.substring(7) : authorization;

// ---- Act 5: draft notes written by the agent on a clinician's behalf ----------------------------------------------
const NOTE_TAG_SYSTEM = "http://clinic.example/tags";
const NOTE_TAG = "agent-draft";

public type DraftNoteRequest record {|
    string patientId;
    string text;
|};

public type DraftNote record {|
    string id;
    string patientId;
    string status;        // "draft" (FHIR docStatus preliminary)
    string date;
    string clinician;     // on whose authority
    string actor;         // who wrote it
    string text;
|};

type Delegation record {|
    string username;
    string name;
    string actor;
|};

// The listener validated signature, issuer, audience and the notes:draft scope. Here: it must be an OBO token
// (RFC 8693 exchange) in which our clinical agent acts for a person.
isolated function delegationOf(string authorization) returns Delegation|error {
    [jwt:Header, jwt:Payload] [_, p] = check jwt:decode(bearerOf(authorization));
    anydata act = p["act"];
    anydata actor = act is map<anydata> ? act["sub"] : ();
    if p["grant_type"] != "urn:ietf:params:oauth:grant-type:token-exchange" || actor !is string {
        return error("draft notes need a delegated (on-behalf-of) token: the agent writes them for a clinician");
    }
    if actor != noteActor {
        return error(string `actor '${actor}' may not draft notes`);
    }
    anydata un = p["username"];
    anydata nm = p["name"];
    return {username: un is string ? un : p.sub ?: "unknown", name: nm is string ? nm : (un is string ? un : "clinician"), actor};
}

isolated function draftDocument(DraftNoteRequest req, Delegation d) returns json {
    string now = time:utcToString(time:utcNow());
    return {
        resourceType: "DocumentReference",
        meta: {tag: [{system: NOTE_TAG_SYSTEM, code: NOTE_TAG, display: "Drafted by the clinical assistant (AI) for a clinician"}]},
        status: "current",
        docStatus: "preliminary",
        'type: {coding: [{system: "http://loinc.org", code: "11506-3", display: "Progress note"}], text: "Progress note (draft)"},
        subject: {reference: "Patient/" + req.patientId},
        date: now,
        author: [{display: d.name + " (" + d.username + ")"}, {display: "Clinical assistant (AI agent, " + d.actor + ")"}],
        description: string `Draft by the clinical assistant on behalf of ${d.name} (ThunderID token exchange). Needs review.`,
        content: [{attachment: {contentType: "text/plain; charset=utf-8", title: "Draft progress note",
            data: req.text.toBytes().toBase64(), creation: now}}]
    };
}

isolated function toNote(json r) returns DraftNote|error {
    json[] authors = check r.author.ensureType();
    json[] content = check r.content.ensureType();
    string b64 = check content[0].attachment.data;
    byte[] bytes = check array:fromBase64(b64);
    string subject = check r.subject.reference;
    return {
        id: check r.id,
        patientId: subject.startsWith("Patient/") ? subject.substring(8) : subject,
        status: (check r.docStatus) == "preliminary" ? "draft" : check r.docStatus,
        date: check r.date,
        clinician: authors.length() > 0 ? check authors[0].display : "",
        actor: authors.length() > 1 ? check authors[1].display : "",
        text: check string:fromBytes(bytes)
    };
}
