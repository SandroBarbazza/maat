import Foundation
import MaatCore
import MCP

/// Verarbeitung einer bereits authentifizierten MCP-Anfrage über das SDK (WP_0019, L30).
///
/// Zustandslos: Jede HTTP-Anfrage erhält einen eigenen `Server` mit eigenem
/// `StatelessHTTPServerTransport`; nach der Antwort werden beide beendet. Damit überlebt keine
/// Sitzung eine Anfrage, ein weiteres `initialize` (zweiter Client, Wiederverbindung) wird wie
/// das erste beantwortet, und gleiche JSON-RPC-IDs paralleler Anfragen stören sich nicht.
enum MCPEndpoint {
    static let serverName = "maat"
    static let fallbackVersion = "0.1.0"
    static let appBundleIdentifier = "ch.sandrobarbazza.maat"
    /// Obergrenze je Anfrage; danach wird der Server beendet und das SDK antwortet mit 500.
    static let requestTimeout: Duration = .seconds(60)

    static let serverVersion: String = {
        guard Bundle.main.bundleIdentifier == appBundleIdentifier,
              let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              !version.isEmpty
        else {
            return fallbackVersion
        }
        return version
    }()

    static func respond(to request: HTTPRequest, tools: any ModelToolHandling) async -> HTTPResponse {
        // Validierung von Accept, Content-Type und Protokollversion nach SDK-Vorgabe. Die Prüfung
        // von Origin hat `RequestGate` bereits erledigt; eine Host-Prüfung ist nicht vorgesehen.
        let transport = StatelessHTTPServerTransport(
            validationPipeline: StandardValidationPipeline(validators: [
                AcceptHeaderValidator(mode: .jsonOnly),
                ContentTypeValidator(),
                ProtocolVersionValidator(),
            ])
        )
        let server = Server(
            name: serverName,
            version: serverVersion,
            capabilities: Server.Capabilities(tools: Server.Capabilities.Tools())
        )
        await register(on: server, tools: tools)

        do {
            try await server.start(transport: transport)
        } catch {
            return .error(statusCode: 500, .internalError("Der MCP-Dienst konnte die Anfrage nicht annehmen."))
        }

        let watchdog = Task {
            try? await Task.sleep(for: requestTimeout)
            if !Task.isCancelled {
                await server.stop()
            }
        }
        let response = await transport.handleRequest(request)
        watchdog.cancel()
        await server.stop()
        return response
    }

    // MARK: Werkzeuge

    private static func register(on server: Server, tools: any ModelToolHandling) async {
        await server.withMethodHandler(ListTools.self) { _ in
            let specs = await tools.tools()
            return ListTools.Result(tools: specs.map(tool(from:)))
        }

        await server.withMethodHandler(CallTool.self) { params in
            let httpRequest = Server.currentHandlerContext?.httpContext
            let raw = rawCall(from: httpRequest?.body)
            let name: String
            let arguments: JSONValue
            if let raw, raw.name == params.name {
                name = raw.name
                arguments = raw.arguments
            } else {
                name = params.name
                arguments = jsonValue(from: params.arguments)
            }
            let clientName = RequestGate.clientName(userAgent: httpRequest?.header("User-Agent"))
            let outcome = await tools.call(
                ToolCall(id: UUID().uuidString, name: name, arguments: arguments),
                origin: .mcp(clientName: clientName)
            )
            return try callResult(from: outcome)
        }
    }

    static func tool(from spec: ToolSpec) -> Tool {
        Tool(
            name: spec.name,
            description: spec.description,
            inputSchema: value(from: spec.inputSchema),
            annotations: spec.isWrite ? nil : Tool.Annotations(readOnlyHint: true)
        )
    }

    /// Genau ein Textinhalt mit dem JSON der Antwort, `structuredContent` gleich diesem Inhalt.
    /// `sourceTags` und `proposalID` gehen nicht nach aussen.
    static func callResult(from outcome: ToolOutcome) throws -> CallTool.Result {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data: Data
        do {
            data = try encoder.encode(outcome.content)
        } catch {
            throw MCPError.internalError("Die Antwort des Werkzeugs konnte nicht kodiert werden.")
        }
        let structured: Value? = value(from: outcome.content)
        return CallTool.Result(
            content: [.text(text: String(decoding: data, as: UTF8.self), annotations: nil, _meta: nil)],
            structuredContent: structured,
            isError: outcome.isError
        )
    }

    // MARK: JSON

    /// Name und Argumente unverändert aus dem rohen Körper der Anfrage, damit keine Umdeutung
    /// des SDK (z. B. Data-URLs) die Argumente verändert.
    static func rawCall(from body: Data?) -> (name: String, arguments: JSONValue)? {
        guard let body,
              case .object(let message)? = try? JSONDecoder().decode(JSONValue.self, from: body),
              case .object(let params)? = message["params"],
              case .string(let name)? = params["name"]
        else {
            return nil
        }
        switch params["arguments"] {
        case nil, .null?:
            return (name, .object([:]))
        case .object(let arguments)?:
            return (name, .object(arguments))
        default:
            return nil
        }
    }

    static func jsonValue(from arguments: [String: Value]?) -> JSONValue {
        guard let arguments,
              let data = try? JSONEncoder().encode(arguments),
              let decoded = try? JSONDecoder().decode(JSONValue.self, from: data)
        else {
            return .object([:])
        }
        return decoded
    }

    static func value(from json: JSONValue) -> Value {
        switch json {
        case .null:
            return .null
        case .bool(let flag):
            return .bool(flag)
        case .number(let number):
            if number.rounded() == number, abs(number) < 9.0e15 {
                return .int(Int(number))
            }
            return .double(number)
        case .string(let text):
            return .string(text)
        case .array(let items):
            return .array(items.map(value(from:)))
        case .object(let members):
            return .object(members.mapValues(value(from:)))
        }
    }
}
