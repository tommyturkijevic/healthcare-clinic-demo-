// Act 5: draft a clinical note ON BEHALF OF the signed-in clinician (RFC 8693 token exchange at the clinic's ThunderID).
//
//   clinician token (X-User-Token, from the clinic API) ─┐
//   agent's own ThunderID token (client_credentials) ─────┼─> ThunderID /oauth2/token (token-exchange, scope notes:draft)
//                                                          └─> OBO token: sub = clinician, act.sub = this agent
//   OBO token ──> clinic API POST /notes ──> HAPI DocumentReference (docStatus preliminary = draft)
//
// Two trust domains on purpose: Agent Manager's AgentID (AMP's Thunder) governs the agent's MCP tools; the clinic's
// ThunderID governs what the agent may do for a person. The exchange can never add a scope the clinician lacks
// (Nurse Kim gets a token without notes:draft); the clinic API also pins the actor. Tokens are never logged.
import ballerina/ai;
import ballerina/http;
import ballerina/jwt;
import ballerina/url;

configurable string thunderidUrl = "http://thunderid-service.clinic.svc.cluster.local:8090";
configurable string thunderidIssuer = "http://idp.clinic.localhost:8080";
configurable string clinicApi = "http://clinic.localhost/api";               // resource server (RFC 8707 resource)
configurable string clinicApiUrl = "http://fhir-facade.clinic.svc.cluster.local:8080";
configurable string oboClientId = "clinical-agent";
configurable string oboClientSecret = "";                                       // BAL_CONFIG_VAR_OBOCLIENTSECRET (AMP, sensitive)

const TOKEN_EXCHANGE = "urn:ietf:params:oauth:grant-type:token-exchange";
const ACCESS_TOKEN_TYPE = "urn:ietf:params:oauth:token-type:access_token";
const CTX_USER_TOKEN = "clinicianToken";
const CTX_USER_NAME = "clinicianName";

final http:Client thunderid = check new (thunderidUrl, timeout = 20);
final http:Client clinic = check new (clinicApiUrl, timeout = 30);

// The clinician's token is checked here too (issuer, audience, signature) before it is used as a subject token.
final jwt:ValidatorConfig & readonly clinicianJwt = {
    issuer: thunderidIssuer,
    audience: clinicApi,
    signatureConfig: {jwksConfig: {url: thunderidUrl + "/oauth2/jwks"}}
};

# Validates the clinician token from the clinic API and returns the per-run tool context.
# + token - the clinician's ThunderID access token, if the clinic API sent one
# + return - context for agent.run
isolated function clinicianContext(string? token) returns ai:Context {
    ai:Context ctx = new;
    if token is string && token != "" {
        jwt:Payload|jwt:Error p = jwt:validate(token, clinicianJwt);
        if p is jwt:Payload {
            ctx.set(CTX_USER_TOKEN, token);
            anydata nm = p["name"];
            ctx.set(CTX_USER_NAME, nm is string ? nm : p.sub ?: "the clinician");
        }
    }
    return ctx;
}

# Writes a DRAFT progress note to the patient's record on behalf of the signed-in clinician, who reviews it later.
# Use it whenever the clinician asks to note, record, document or draft something in free text.
# + ctx - run context (the clinician's identity; not a model input)
# + patientId - FHIR id of the patient in context
# + text - the note: clinical content only, concise, no identifiers
# + return - the stored draft, or why it was refused
@ai:AgentTool
isolated function draftClinicalNote(ai:Context ctx, string patientId, string text) returns json|error {
    if !ctx.hasKey(CTX_USER_TOKEN) {
        return error("No signed-in clinician for this request, so there is no one to act for. Nothing was written.");
    }
    string userToken = check ctx.getWithType(CTX_USER_TOKEN);
    string clinician = check ctx.getWithType(CTX_USER_NAME);
    string actorToken = check agentToken();
    map<json> obo = check tokenCall({
        grant_type: TOKEN_EXCHANGE,
        subject_token: userToken,
        subject_token_type: ACCESS_TOKEN_TYPE,
        actor_token: actorToken,
        actor_token_type: ACCESS_TOKEN_TYPE,
        'resource: clinicApi,
        scope: "notes:draft"
    });
    string scopes = obo["scope"] is string ? <string>obo["scope"] : "";
    if !re `\s`.split(scopes).some(s => s == "notes:draft") {
        return error(string `ThunderID refused to delegate notes:draft: ${clinician} is not allowed to draft notes, ` +
            "so the agent may not do it for them. Nothing was written.");
    }
    http:Response res = check clinic->post("/notes", {patientId, text},
        {"Authorization": "Bearer " + check obo["access_token"].ensureType(string)});
    json body = check res.getJsonPayload();
    if res.statusCode >= 300 {
        return error(string `The clinic API refused the draft (${res.statusCode}): ${(check body.message).toString()}`);
    }
    return {status: "draft saved for review", noteId: check body.id, onBehalfOf: clinician, writtenBy: "clinical assistant",
        delegation: "ThunderID token exchange (RFC 8693): sub = clinician, act = agent, scope notes:draft"};
}

isolated function agentToken() returns string|error {
    map<json> t = check tokenCall({grant_type: "client_credentials", 'resource: clinicApi});
    return t["access_token"].ensureType(string);
}

isolated function tokenCall(map<string> form) returns map<json>|error {
    string body = string:'join("&", ...from [string, string] [k, v] in form.entries()
        select k + "=" + check url:encode(v, "UTF-8"));
    http:Request req = new;
    req.setTextPayload(body, "application/x-www-form-urlencoded");
    req.setHeader("Authorization", "Basic " + (oboClientId + ":" + oboClientSecret).toBytes().toBase64());
    http:Response res = check thunderid->post("/oauth2/token", req);
    json j = check res.getJsonPayload();
    if res.statusCode >= 300 || j !is map<json> {
        string code = j is map<json> && j["error"] is string ? <string>j["error"] : res.statusCode.toString();
        return error(string `ThunderID token request failed: ${code}`);
    }
    return j;
}
