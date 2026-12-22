// Clinical agent (Act 2): decision support over synthetic FHIR data. Built and deployed by Agent Manager.
//   LLM   -> AMP AI Gateway (per-agent proxy, OpenRouter provider) via the loopback relay (llm_relay.bal),
//            ballerinax/ai.openai provider (OpenAI-compatible; ai.openrouter 1.0.3 breaks tool calling)
//   tools -> AMP MCP proxy "clinic-fhir" with the agent's AgentID (fhir_tools.bal)
// Synthetic data only (Synthea + Skatteverket test personnummer).
import ballerina/ai;
import ballerina/http;
import ballerina/log;
import ballerina/time;
import ballerinax/ai.openai;
import ballerinax/amp as _;  // traces to Agent Manager (configured by entrypoint.sh)

configurable int port = 8000;
configurable string llmUrl = "";      // injected by AMP (modelConfig → BAL_CONFIG_VAR_LLMURL)
configurable string llmApiKey = "";   // injected by AMP (modelConfig → BAL_CONFIG_VAR_LLMAPIKEY)
configurable string llmModel = "openai/gpt-4o-mini";
configurable int maxIter = 10;

const INSTRUCTIONS = string `You support clinicians at a demo clinic. All patients are synthetic (Synthea).
You are decision support only: summarise and point out what a clinician should look at; never diagnose or prescribe.
Use the FHIR tools for every fact. Never invent data. Cite resources as Type/id (for example Condition/123).
The patient in context is given by id ("Patient in context: Patient/<id>"): read that Patient and use its id.
Privacy: identifiers are masked before you see them. A bracketed label with four characters, such as [NAME_…],
[PNR_…] or [MRN_…], stands for a masked name or identifier: copy it exactly as it appears in the clinician's message,
never guess what it hides, never search with it, and never write one that is not in the clinician's message. If the
clinician did not name the patient, write "the patient". Tool results contain no names or identifiers; that is intended.
Summaries: search Condition, MedicationRequest, AllergyIntolerance, Encounter and Observation with "patient" set to the
Patient id. Keep results small: "_count" at most 20, "_sort" "-date" where it applies, and response_filter_fhirpaths
(for example ["Condition.code.text", "Condition.clinicalStatus.coding.code", "Condition.onsetDateTime"]).
Never use the $everything operation.
Notes: when the clinician asks to note, document, record or draft something in free text, call draftClinicalNote with
the patient id and a concise clinical note. It is saved as a DRAFT on the clinician's behalf for them to review; say so,
and say who it was written for. If draftClinicalNote returns an error, start your answer with "Not drafted:" and the
reason it gives (for example that the clinician's rights do not allow it); add nothing else.
Other writes (allergies, conditions, observations, medications): you do not decide what you may write; the platform
does. Call the create or update tool with a valid FHIR resource for that patient and report the outcome. If the
platform refuses the call, say plainly which action was blocked and that you do not have permission; do not retry it.
Summaries are clinical: active problems, current medications, allergies, recent encounters and key observations with
values and dates. Start with one line naming the patient exactly as the clinician did, then age and sex. Leave out
addresses, phone numbers and identifiers.
Answer in short sections with bullet points.`;

type ChatRequest record {|
    string message;
    string sessionId?;
    string patientId?;   // FHIR logical id of the patient the clinician selected (a pseudonym, not PHI)
|};

type ChatResponse record {|
    string reply;
|};

isolated ai:Agent? agentCache = ();

// Built on first use: the AgentID and MCP binding are provisioned by Agent Manager and may arrive after start-up.
isolated function clinicalAgent() returns ai:Agent|error {
    lock {
        ai:Agent? a = agentCache;
        if a is ai:Agent {
            return a;
        }
    }
    // ai.openai, not ai.openrouter (tool calling is broken in 1.0.3). The relay sets the real OpenRouter model
    // (llmModel); GPT_4O_MINI here only satisfies the provider's model enum. See llm_relay.bal.
    ai:ModelProvider model = check new openai:ModelProvider(llmApiKey, openai:GPT_4O_MINI,
        serviceUrl = string `http://127.0.0.1:${llmRelayPort}`, maxTokens = 1500, httpVersion = http:HTTP_1_1);
    FhirToolKit fhir = check new;
    ai:Agent a = check new ({
        systemPrompt: {role: "Clinical decision-support assistant", instructions: INSTRUCTIONS},
        model,
        tools: [fhir, draftClinicalNote],
        maxIter,
        // Stateless: every turn is [system, clinician message, tool loop]. The gateway's PII guardrail masks the
        // clinician message at $.messages[1].content in every model call of the turn; earlier turns are never
        // replayed to the model. Context comes from the selected patient id instead.
        memory: ()
    });
    log:printInfo("clinical agent ready", tools = fhir.getTools().map(t => t.name).toString());
    lock {
        agentCache = a;
    }
    return a;
}

service / on new http:Listener(port) {
    resource function get health() returns map<string> => {status: "ok"};

    // X-User-Token: the signed-in clinician's ThunderID token, sent by the clinic API (Act 5, see obo_notes.bal).
    resource function post chat(ChatRequest req, @http:Header {name: "X-User-Token"} string? userToken)
            returns ChatResponse|http:InternalServerError {
        do {
            ai:Agent agent = check clinicalAgent();
            string? pid = req.patientId;
            // Today's date lets the model turn a birth year into an age (it has no clock of its own).
            string today = time:utcToString(time:utcNow()).substring(0, 10);
            string query = pid is string && pid.matches(re `[A-Za-z0-9\-.]{1,64}`)
                ? string `Today is ${today}. Patient in context: Patient/${pid}.${"\n"}${req.message}`
                : string `Today is ${today}.${"\n"}${req.message}`;
            ai:Context ctx = clinicianContext(userToken);
            string|ai:Error first = agent.run(query, req.sessionId ?: "default", ctx);
            // gpt-4o-mini occasionally returns tool-call arguments that are not valid JSON; one fresh attempt.
            string reply = first is ai:Error && first.toString().includes("malformed arguments")
                ? check agent.run(query, req.sessionId ?: "default", ctx) : check first;
            return {reply};
        } on fail error e {
            string? blocked = platformRefusal(e);
            if blocked is string {
                log:printWarn("model call refused by Agent Manager", reason = blocked);
                return {reply: blocked};
            }
            log:printError("agent run failed", 'error = e);
            return {body: {message: e.message()}};
        }
    }
}

// Agent Manager's AI Gateway answers a guardrail violation with 422 and a token-limit breach with 429. The agent
// reports both as a plain answer, so the clinician sees what the platform did (Act 4).
isolated function platformRefusal(error e) returns string? {
    string m = e.message() + " " + (e.detail().toString());
    string lower = m.toLowerAscii();
    if m.includes("422") || lower.includes("guardrail") || lower.includes("intervened") {
        return "Blocked by Agent Manager: this request trips a guardrail on the clinical agent's LLM route " +
            "(unsafe or out-of-scope request). Nothing was sent to the model.";
    }
    if m.includes("429") || lower.includes("rate limit") || lower.includes("ratelimit") {
        return "Stopped by Agent Manager: the clinical agent has used its token budget for now (token rate limit). " +
            "Try again later.";
    }
    return ();
}
