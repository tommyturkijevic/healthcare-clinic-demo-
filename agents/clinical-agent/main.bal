// Clinical agent (Act 2): decision support over synthetic FHIR data. Built and deployed by Agent Manager.
//   LLM   -> AMP AI Gateway (per-agent proxy, OpenRouter provider) via the loopback relay (llm_relay.bal)
//   tools -> AMP MCP proxy "clinic-fhir" with the agent's AgentID (fhir_tools.bal)
// Synthetic data only (Synthea + Skatteverket test personnummer).
import ballerina/ai;
import ballerina/http;
import ballerina/log;
import ballerinax/ai.openrouter;
import ballerinax/amp as _;  // traces to Agent Manager (configured by entrypoint.sh)

configurable int port = 8000;
configurable string llmUrl = "";      // injected by AMP (modelConfig → BAL_CONFIG_VAR_LLMURL)
configurable string llmApiKey = "";   // injected by AMP (modelConfig → BAL_CONFIG_VAR_LLMAPIKEY)
configurable string llmModel = "openai/gpt-4o-mini";
configurable int maxIter = 10;

const INSTRUCTIONS = string `You support clinicians at a demo clinic. All patients are synthetic (Synthea).
You are decision support only: summarise and point out what a clinician should look at; never diagnose or prescribe.
Use the FHIR tools for every fact. Never invent data. Cite resources as Type/id (for example Condition/123).
Finding a patient: search Patient by name ("name"), family name ("family") or identifier.
Summaries: search Condition, MedicationRequest, AllergyIntolerance, Encounter and Observation with "patient" set to the
Patient id. Keep results small: "_count" at most 20, "_sort" "-date" where it applies, and response_filter_fhirpaths
(for example ["Condition.code.text", "Condition.clinicalStatus.coding.code", "Condition.onsetDateTime"]).
Never use the $everything operation.
Some tools may be refused by the platform. If a tool call is refused, say plainly which action was blocked and that
you do not have permission for it; do not retry it.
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
    ai:ModelProvider model = check new openrouter:ModelProvider(llmApiKey, modelType = llmModel,
        serviceUrl = string `http://127.0.0.1:${llmRelayPort}`, httpVersion = http:HTTP_1_1);
    ai:ToolConfig[] tools = check fhirToolConfigs();
    ai:Agent a = check new ({
        systemPrompt: {role: "Clinical decision-support assistant", instructions: INSTRUCTIONS},
        model,
        tools,
        maxIter
    });
    log:printInfo("clinical agent ready", tools = tools.map(t => t.name).toString());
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
