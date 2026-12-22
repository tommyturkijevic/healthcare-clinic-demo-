// Loopback relay between ballerinax/ai.openrouter and the AMP AI Gateway.
//
// Why: ai.openrouter 1.0.3 always sends `Authorization: Bearer <key>`. The per-agent LLM proxy that AMP 1.0.0
// injects (BAL_CONFIG_VAR_LLMURL / LLMAPIKEY) only validates keys through the provider's built-in API-key
// security, which compares the whole header value and cannot strip a "Bearer " prefix (docs/VERIFICATION_LOG.md,
// 22 Dec). This relay listens on 127.0.0.1 only, moves the key into the `API-Key` header and forwards the
// request unchanged. Nothing is logged; synthetic data only.
import ballerina/http;

configurable int llmRelayPort = 8099;

final http:Client gatewayClient = check new (llmUrl, httpVersion = http:HTTP_1_1, timeout = 120);

listener http:Listener relayListener = new (llmRelayPort, host = "127.0.0.1");

service / on relayListener {
    resource function post [string... path](http:Request req) returns http:Response|error {
        string auth = check req.getHeader("Authorization");
        string key = auth.startsWith("Bearer ") ? auth.substring(7) : auth;
        req.removeHeader("Authorization");
        req.setHeader("API-Key", key);
        return gatewayClient->forward("/" + string:'join("/", ...path), req);
    }
}
