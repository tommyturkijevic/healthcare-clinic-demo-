// Clinical agent (Act 2): decision support over synthetic FHIR data. Built and deployed by Agent Manager.
//   LLM   -> AMP AI Gateway (per-agent proxy, OpenRouter provider) via the loopback relay (llm_relay.bal),
//            ballerinax/ai.openai provider (OpenAI-compatible; ai.openrouter 1.0.3 breaks tool calling)
//   tools -> AMP MCP proxy "clinic-fhir" with the agent's AgentID (fhir_tools.bal)
// Synthetic data only (Synthea + Skatteverket test personnummer).
import ballerina/ai;
import ballerina/http;
import ballerina/log;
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
Finding a patient: search Patient with "family" (surname) and "given" (first name) as separate parameters; a
full name in one parameter finds nothing. If that finds nothing, try "family" alone. Identifiers also work
("identifier": "http://clinic.example/mrn|MRN-100001").
Summaries: search Condition, MedicationRequest, AllergyIntolerance, Encounter and Observation with "patient" set to the
Patient id. Keep results small: "_count" at most 20, "_sort" "-date" where it applies, and response_filter_fhirpaths
(for example ["Condition.code.text", "Condition.clinicalStatus.coding.code", "Condition.onsetDateTime"]).
Never use the $everything operation.
Writing: you do not decide what you may write; the platform does. When asked to record, add or change data, call the
create or update tool with a valid FHIR resource for that patient, and report the outcome. If the platform refuses the
call, say plainly which action was blocked and that you do not have permission for it; do not retry it.
Summaries are clinical: active problems, current medications, allergies, recent encounters and key observations with
values and dates. Leave out addresses, phone numbers, identifiers and other demographics beyond age and sex.
Answer in short sections with bullet points.`;

type ChatRequest record {|
    string message;
    string sessionId?;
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
        tools: [fhir],
        maxIter
    });
    log:printInfo("clinical agent ready", tools = fhir.getTools().map(t => t.name).toString());
    lock {
        agentCache = a;
    }
    return a;
}

service / on new http:Listener(port) {
    resource function get health() returns map<string> => {status: "ok"};

    resource function post chat(ChatRequest req) returns ChatResponse|http:InternalServerError {
        do {
            ai:Agent agent = check clinicalAgent();
            string reply = check agent.run(req.message, sessionId = req.sessionId ?: "default");
            return {reply};
        } on fail error e {
            log:printError("agent run failed", 'error = e);
            return {body: {message: e.message()}};
        }
    }
}
