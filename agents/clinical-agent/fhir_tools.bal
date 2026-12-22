// FHIR tools through the Agent Manager MCP proxy "clinic-fhir" (Phase 3, Act 2).
//
//   agent ──AgentID token──> AMP gateway runtime /clinic/fhir/mcp ──> fhir-mcp (ns clinic) ──> HAPI
//
// * AgentID: Agent Manager injects AMP_AGENTID_CLIENT_ID/_SECRET/_TOKEN_ENDPOINT. The mcp.v2 client fetches and
//   refreshes a client_credentials token itself. Its RFC 8707 `resource` must be the proxy's registered URL, which
//   AMP injects as CLINIC_FHIR_MCP_URL (the gateway's external vhost). The agent sandbox cannot reach that vhost, so
//   requests go to the in-cluster gateway runtime on the same path, as AMP does for the LLM URL.
// * AMP's Thunder grants only the scopes of the agent's role (clinic-fhir:read), whatever is requested.
// * The gateway enforces a scope per tool: create/update get 403 there, not in this code. tools/list is not
//   filtered by the proxy, so the agent chooses what to offer the model: read tools, plus (offerWriteTools) the
//   write tools so a write attempt is visibly blocked by the platform. delete and get_user are never offered.
// * The proxy does not keep MCP sessions (no Mcp-Session-Id comes back); fhir-mcp answers without one.
import ballerina/ai;
import ballerina/http;
import ballerina/mcp.v2 as mcpv2;
import ballerina/os;

configurable string gatewayRuntime = "http://api-platform-default-default-gw-gateway-gateway-runtime.default-default:22893";
configurable boolean offerWriteTools = true;

const READ_TOOLS = ["get_capabilities", "search", "read"];
const WRITE_TOOLS = ["create", "update"];

final string fhirMcpResource = os:getEnv("CLINIC_FHIR_MCP_URL");   // e.g. http://default-default.gateway.localhost:19080/clinic/fhir/mcp

final mcpv2:StreamableHttpClient fhirMcp = check new (fhirMcpUrl(), protocolMode = "legacy", httpConfig = {
    httpVersion: http:HTTP_1_1,
    timeout: 60,
    auth: {
        tokenUrl: os:getEnv("AMP_AGENTID_TOKEN_ENDPOINT"),
        clientId: os:getEnv("AMP_AGENTID_CLIENT_ID"),
        clientSecret: os:getEnv("AMP_AGENTID_CLIENT_SECRET"),
        scopes: ["clinic-fhir:read"],
        optionalParams: {"resource": fhirMcpResource}
    }
});

// Same path as the registered proxy URL, on the in-cluster gateway runtime.
isolated function fhirMcpUrl() returns string {
    if fhirMcpResource == "" {
        return gatewayRuntime + "/clinic/fhir/mcp";
    }
    int? i = fhirMcpResource.indexOf("/", "http://".length());
    return gatewayRuntime + (i is int ? fhirMcpResource.substring(i) : "/clinic/fhir/mcp");
}

# Calls a FHIR MCP tool through the Agent Manager MCP proxy. A 403 means the platform refused the tool.
# + params - tool name and arguments
# + return - the tool result
@ai:AgentTool
isolated function callFhirTool(mcpv2:CallToolParams params) returns mcpv2:CallToolResult|error {
    string? refused = patientLookupRefusal(params);
    if refused is string {
        return error(refused);
    }
    mcpv2:CallToolResult|error res = fhirMcp->callTool(withoutPatientFilters(params));
    if res is error {
        string msg = res.message();
        if msg.includes("403") || msg.toLowerAscii().includes("forbidden") {
            return error(string `Agent Manager refused tool '${params.name}' for this agent (403: not granted to its AgentID role).`);
        }
        return res;
    }
    return minimizeResult(res);   // patient identifiers never reach the model (phi_minimize.bal)
}

// ai:Agent wraps tool arguments into CallToolParams only for tools that come from an ai:McpBaseToolKit; plain
// ToolConfigs from getPermittedMcpToolConfigs get their raw arguments and the dispatcher receives nil.
isolated class FhirToolKit {
    *ai:McpBaseToolKit;
    private final ai:ToolConfig[] & readonly tools;

    isolated function init() returns error? {
        ai:ToolConfig[] configs = check fhirToolConfigs();
        self.tools = from ai:ToolConfig t in configs
            select {name: t.name, description: t.description, parameters: t.parameters.cloneReadOnly(), caller: t.caller};
    }

    public isolated function getTools() returns ai:ToolConfig[] => self.tools;
}

isolated function fhirToolConfigs() returns ai:ToolConfig[]|error {
    map<ai:FunctionTool> permitted = {};
    foreach string t in READ_TOOLS {
        permitted[t] = callFhirTool;
    }
    if offerWriteTools {
        foreach string t in WRITE_TOOLS {
            permitted[t] = callFhirTool;
        }
    }
    return ai:getPermittedMcpToolConfigs(fhirMcp, {name: "clinical-agent", version: "0.3.0"}, permitted);
}

// Minimum necessary: the agent works on the patient the clinician selected (sent by id). Finding patients by name or
// identifier is refused here, so a masked identifier from the clinician's message is never used for a lookup.
final readonly & string[] PATIENT_ID_PARAMS = ["_id", "id", "_count", "_elements"];

isolated function patientLookupRefusal(mcpv2:CallToolParams params) returns string? {
    if params.name != "search" {
        return ();
    }
    json|error a = (params.arguments ?: {}).toJson();
    if a !is map<json> || a["type"] != "Patient" {
        return ();
    }
    map<json> args = a;
    if args["type"] != "Patient" {
        return ();
    }
    json sp = args["searchParam"];
    if sp is map<json> {
        foreach string k in sp.keys() {
            if PATIENT_ID_PARAMS.indexOf(k) is () {
                return "Patient search by name or identifier is not allowed. Use the patient in context " +
                    "(selected by the clinician in the clinic app): read Patient/<id>.";
            }
        }
    }
    return ();
}

// A field-filtered Patient result (response_filter_fhirpaths) comes back without resourceType, so the Patient
// allow-list in phi_minimize.bal could not recognise it. Patient lookups therefore always fetch whole resources.
isolated function withoutPatientFilters(mcpv2:CallToolParams params) returns mcpv2:CallToolParams {
    record {} args = params.arguments ?: {};
    anydata id = args["id"];
    boolean patient = args["type"] == "Patient" || (id is string && id.startsWith("Patient/"));
    if !patient || !args.hasKey("response_filter_fhirpaths") {
        return params;
    }
    record {} copy = {};
    foreach [string, anydata] [k, v] in args.entries() {
        if k != "response_filter_fhirpaths" {
            copy[k] = v;
        }
    }
    mcpv2:CallToolParams out = {...params};
    out.arguments = copy;
    return out;
}
