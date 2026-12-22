// Clinical agent. Phase 0 skeleton: proves that Agent Manager can build (amp-docker) and deploy it, and that
// the LLM call goes through the AMP AI Gateway (OpenRouter provider). Synthetic data only.
import ballerina/ai;
import ballerina/http;
import ballerina/log;
import ballerinax/ai.openrouter;
import ballerinax/amp as _;  // traces to Agent Manager (configured by entrypoint.sh)

configurable int port = 8000;
configurable string llmUrl = "";      // injected by AMP (modelConfig → BAL_CONFIG_VAR_LLMURL)
configurable string llmApiKey = "";   // injected by AMP (modelConfig → BAL_CONFIG_VAR_LLMAPIKEY)
configurable string llmModel = "openai/gpt-4o-mini";

type ChatRequest record {|
    string message;
|};

type ChatResponse record {|
    string reply;
|};

service / on new http:Listener(port) {
    resource function get health() returns map<string> => {status: "ok"};

    resource function post chat(ChatRequest req) returns ChatResponse|http:InternalServerError {
        do {
            ai:ModelProvider model = check new openrouter:ModelProvider(llmApiKey, modelType = llmModel,
                serviceUrl = string `http://127.0.0.1:${llmRelayPort}`, httpVersion = http:HTTP_1_1);
            ai:ChatAssistantMessage res = check model->chat([{role: ai:USER, content: req.message}]);
            return {reply: res.content ?: ""};
        } on fail error e {
            log:printError("LLM call failed", 'error = e);
            return {body: {message: e.message()}};
        }
    }
}
