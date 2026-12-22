// Minimum necessary at the tool boundary (Phase 4, Act 3).
//
// FHIR results are reduced before the model sees them, so patient identifiers never enter a prompt that goes to the
// cloud LLM, in any step of the agent loop:
//   * Patient: an allow-list (id, gender, birth YEAR, deceased, marital status). Name, identifiers (MRN,
//     personnummer, SSN), address, telecom, contacts, photos and Synthea's identity extensions are dropped.
//   * Any reference to a Patient loses its "display" (Encounter.subject, Claim.patient carry the full name).
//   * Narratives (text.div) are dropped everywhere; attachment data (base64 clinical notes) is omitted.
// The clinician's own message is protected separately, by Agent Manager's PII-masking guardrail on the gateway,
// which also restores the identifiers in the reply. The two layers cover different parts of the prompt; see
// docs/VERIFICATION_LOG.md (Phase 4) for why the gateway alone cannot cover tool results.
import ballerina/mcp.v2 as mcpv2;

final readonly & string[] PATIENT_KEEP = ["resourceType", "id", "gender", "birthDate", "deceasedBoolean",
    "deceasedDateTime", "maritalStatus"];

// MCP results arrive read-only: build new values instead of editing them.
// Identifier patterns redacted wherever text goes back to the model: tool results (the FHIR server echoes a bad id
// in its error) and, in the relay, earlier tool-call arguments. Personnummer, MRN, e-mail.
final string:RegExp PNR_RE = re `(?:19|20)?[0-9]{6}[-+]?[0-9]{4}`;
final string:RegExp MRN_RE = re `MRN-[0-9]{6}`;
final string:RegExp EMAIL_RE = re `[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}`;

isolated function redactIdentifiers(string s) returns string =>
    EMAIL_RE.replaceAll(MRN_RE.replaceAll(PNR_RE.replaceAll(s, "[redacted]"), "[redacted]"), "[redacted]");

// Observation (or component) codes whose free-text value identifies the patient. LOINC 56799-0 = Address.
final readonly & string[] SENSITIVE_CODES = ["56799-0"];

isolated function hasCode(json code, readonly & string[] codes) returns boolean {
    if code !is map<json> || code["coding"] !is json[] {
        return false;
    }
    foreach json c in <json[]>code["coding"] {
        if c is map<json> && c["code"] is string && codes.indexOf(<string>c["code"]) !is () {
            return true;
        }
    }
    return false;
}

isolated function minimizeResult(mcpv2:CallToolResult r) returns mcpv2:CallToolResult {
    mcpv2:ContentBlock[] content = from mcpv2:ContentBlock c in r.content select minimizeBlock(c);
    map<anydata> out = {};
    foreach [string, anydata] [k, v] in r.entries() {
        out[k] = v;
    }
    out["content"] = content;
    json sc = r?.structuredContent;
    if sc !is () {
        out["structuredContent"] = minimize(sc);
    }
    mcpv2:CallToolResult|error res = out.cloneWithType();
    return res is mcpv2:CallToolResult ? res : {content: [], isError: true};   // fail closed: never pass raw data on
}

isolated function minimizeBlock(mcpv2:ContentBlock c) returns mcpv2:ContentBlock {
    if c !is mcpv2:TextContent {
        return c;
    }
    json|error parsed = c.text.fromJsonString();
    string text = parsed is error ? c.text : minimize(parsed).toJsonString();   // plain text: a server message
    mcpv2:TextContent t = {'type: "text", text: redactIdentifiers(text)};
    mcpv2:Annotations? a = c?.annotations;
    if a !is () {
        t.annotations = a;
    }
    return t;
}

isolated function minimize(json j) returns json {
    if j is json[] {
        return from json x in j select minimize(x);
    }
    if j !is map<json> {
        return j;
    }
    if j["resourceType"] == "Patient" {
        map<json> kept = {};
        foreach string k in PATIENT_KEEP {
            if j.hasKey(k) {
                kept[k] = j[k];
            }
        }
        json birth = kept["birthDate"];
        if birth is string && birth.length() > 4 {
            kept["birthDate"] = birth.substring(0, 4);   // a year is a valid FHIR date
        }
        return kept;
    }
    if j.hasKey("valueString") && hasCode(j["code"], SENSITIVE_CODES) {
        map<json> copy = {...j};
        copy["valueString"] = "[omitted]";   // e.g. Synthea's PRAPARE "Address" answer: the street address as text
        return minimize(copy);
    }
    json ref = j["reference"];
    boolean patientRef = ref is string && (ref.startsWith("Patient/") || ref.includes("/Patient/"));
    map<json> out = {};
    foreach [string, json] [k, v] in j.entries() {
        if k == "text" && v is map<json> && v.hasKey("div") {
            continue;
        }
        if k == "display" && patientRef {
            continue;
        }
        if k == "data" && j.hasKey("contentType") {
            out[k] = "[omitted]";
            continue;
        }
        out[k] = minimize(v);
    }
    return out;
}
