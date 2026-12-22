// Loopback relay between the Ballerina model provider and the AMP AI Gateway (per-agent LLM proxy).
//
// 1. Auth: Ballerina model providers send `Authorization: Bearer <key>`. The per-agent LLM proxy that AMP 1.0.0
//    injects (BAL_CONFIG_VAR_LLMURL / LLMAPIKEY) only validates keys through the provider's built-in API-key
//    security, which compares the whole header value and cannot strip "Bearer " (docs/VERIFICATION_LOG.md, 22 Dec).
//    The relay moves the key into the `API-Key` header.
// 2. Model: the agent uses ballerinax/ai.openai 1.6.0, because ai.openrouter 1.0.3 breaks tool calling (sends only
//    the first tool call, and its tool_call_id never matches). ai.openai only accepts OpenAI model names
//    (gpt-4o-mini), while OpenRouter needs "openai/gpt-4o-mini", so the relay sets `model` to llmModel
//    (BAL_CONFIG_VAR_LLMMODEL, set in Agent Manager). Any OpenRouter model can be configured there.
// 3. Privacy (Phase 4): Agent Manager's PII guardrail masks the clinician's message on the way to the model and
//    restores placeholders in the answer, including in tool-call arguments (so a tool gets real values). The agent
//    keeps those restored arguments in its loop history and would send them in the next model call, outside the
//    masked message. The relay redacts identifier patterns (personnummer, MRN, e-mail) in earlier tool-call arguments
//    and drops the arguments of Patient searches other than by id.
// Listens on 127.0.0.1 only. Nothing is logged; synthetic data only.
import ballerina/http;

configurable int llmRelayPort = 8099;

final http:Client gatewayClient = check new (llmUrl, httpVersion = http:HTTP_1_1, timeout = 120);

listener http:Listener relayListener = new (llmRelayPort, host = "127.0.0.1");

service / on relayListener {
    resource function post [string... path](http:Request req) returns http:Response|error {
        string auth = check req.getHeader("Authorization");
        string key = auth.startsWith("Bearer ") ? auth.substring(7) : auth;
        json body = check req.getJsonPayload();
        if body is map<json> && body.hasKey("model") {
            body["model"] = llmModel;
        }
        if body is map<json> && body["messages"] is json[] {
            body["messages"] = redactToolCallHistory(<json[]>body["messages"]);
        }
        http:Request out = new;
        out.setJsonPayload(body);
        out.setHeader("API-Key", key);
        return gatewayClient->post("/" + string:'join("/", ...path), out);
    }
}


isolated function redactToolCallHistory(json[] messages) returns json[] {
    json[] out = [];
    foreach json m in messages {
        if m is map<json> && m["role"] == "assistant" && m["tool_calls"] is json[] {
            map<json> copy = {...m};
            copy["tool_calls"] = from json tc in <json[]>m["tool_calls"] select redactToolCall(tc);
            out.push(copy);
        } else {
            out.push(m);
        }
    }
    return out;
}

isolated function redactToolCall(json tc) returns json {
    if tc !is map<json> || tc["function"] !is map<json> {
        return tc;
    }
    map<json> fn = {...<map<json>>tc["function"]};
    json args = fn["arguments"];
    if args !is string {
        return tc;
    }
    string redacted = redactIdentifiers(args);
    json|error parsed = redacted.fromJsonString();
    // A drafted note may carry names the gateway restored; the model has no need to see its own note text again.
    if fn["name"] == "draftClinicalNote" && parsed is map<json> && parsed.hasKey("text") {
        parsed["text"] = "[note text omitted]";
        redacted = parsed.toJsonString();
    }
    if parsed is map<json> && parsed["type"] == "Patient" && parsed["searchParam"] is map<json> {
        map<json> sp = <map<json>>parsed["searchParam"];
        if sp.keys().some(k => k != "_id" && k != "id" && k != "_count") {
            parsed["searchParam"] = "[redacted]";
            redacted = parsed.toJsonString();
        }
    }
    fn["arguments"] = redacted;
    map<json> copy = {...tc};
    copy["function"] = fn;
    return copy;
}
