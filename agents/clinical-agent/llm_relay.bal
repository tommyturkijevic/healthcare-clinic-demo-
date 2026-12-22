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
        http:Request out = new;
        out.setJsonPayload(body);
        out.setHeader("API-Key", key);
        return gatewayClient->post("/" + string:'join("/", ...path), out);
    }
}
