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

isolated function minimizeResult(mcpv2:CallToolResult r) returns mcpv2:CallToolResult {
    mcpv2:CallToolResult out = r.clone();
    foreach mcpv2:ContentBlock c in out.content {
        if c is mcpv2:TextContent {
            json|error parsed = c.text.fromJsonString();
            if parsed is json {
                c.text = minimize(parsed).toJsonString();
            }
        }
    }
    json sc = out?.structuredContent;
    if sc !is () {
        out.structuredContent = minimize(sc);
    }
    return out;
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
