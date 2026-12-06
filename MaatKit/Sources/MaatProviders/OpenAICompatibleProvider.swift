import Foundation
import MaatCore

/// Adapter für OpenAI-kompatible Chat Completions (OpenAI, Modell auf dem PC; L28).
/// Mit Geheimnis steht es nur im Header `Authorization: Bearer …`; ohne Geheimnis
/// gibt es keinen `Authorization`-Header.
struct OpenAICompatibleProvider: ModelProvider, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    static let chatPath = "/chat/completions"
    static let modelsPath = "/models"

    private let config: ProviderConfig
    private let secret: ProviderSecret?
    private let http: ProviderHTTP

    init(config: ProviderConfig, secret: String?, transport: any HTTPTransport) {
        self.config = config
        let secret = secret.flatMap { $0.isEmpty ? nil : ProviderSecret(value: $0) }
        self.secret = secret
        self.http = ProviderHTTP(transport: transport, redactor: TextRedactor(secret: secret))
    }

    var description: String { "OpenAICompatibleProvider(\(config.name))" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [:]) }

    // MARK: ModelProvider

    func listModels() async throws -> [ModelInfo] {
        if Task.isCancelled {
            throw ModelProviderError.cancelled
        }
        let url = try Endpoint.url(base: config.baseURL, path: Self.modelsPath)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 60
        applyHeaders(to: &request)
        let json = try await http.getJSON(request)
        guard let items = json["data"]?.arrayValue else {
            throw ModelProviderError.invalidResponse("Modellliste ohne `data`")
        }
        return items.compactMap { item in
            guard let id = item["id"]?.stringValue else {
                return nil
            }
            return ModelInfo(id: id, displayName: id)
        }
    }

    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        let provider = self
        return ModelEventStream.make(redactor: http.redactor) { continuation in
            let urlRequest = try provider.makeStreamRequest(request)
            try await ModelEventStream.runSSE(
                request: urlRequest,
                http: provider.http,
                decoder: OpenAIStreamDecoder(redactor: provider.http.redactor),
                dispatchEachDataLine: true,
                continuation: continuation
            )
        }
    }

    // MARK: Anfrage

    private func applyHeaders(to request: inout URLRequest) {
        if let secret {
            request.setValue("Bearer \(secret.value)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "content-type")
    }

    func makeStreamRequest(_ request: ModelRequest) throws(ModelProviderError) -> URLRequest {
        let url = try Endpoint.url(base: config.baseURL, path: Self.chatPath)
        let body = OpenAIRequestBuilder.body(for: request)
        let data: Data
        do {
            data = try JSONCoding.encode(body)
        } catch {
            throw ModelProviderError.badRequest("Anfrage konnte nicht kodiert werden")
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 300
        applyHeaders(to: &urlRequest)
        urlRequest.httpBody = data
        return urlRequest
    }
}

// MARK: - Anfragekörper

enum OpenAIRequestBuilder {
    /// `model`, `stream`, `messages`, `tools` — kein Token-Limit, keine Sampling-Parameter.
    static func body(for request: ModelRequest) -> JSONValue {
        var body: [String: JSONValue] = [
            "model": .string(request.modelID),
            "stream": .bool(true),
            "messages": .array(messages(system: request.system, history: request.messages)),
        ]
        if !request.tools.isEmpty {
            body["tools"] = .array(request.tools.map(tool))
        }
        return .object(body)
    }

    static func tool(_ spec: ToolSpec) -> JSONValue {
        .object([
            "type": .string("function"),
            "function": .object([
                "name": .string(spec.name),
                "description": .string(spec.description),
                "parameters": spec.inputSchema,
            ]),
        ])
    }

    /// Systemtext zuerst; je Werkzeugergebnis eine `tool`-Nachricht; `opaque` wird nie gesendet.
    static func messages(system: String, history: [ChatMessage]) -> [JSONValue] {
        var result: [JSONValue] = []
        if !system.isEmpty {
            result.append(.object(["role": .string("system"), "content": .string(system)]))
        }
        for message in history {
            switch message.role {
            case .user:
                result.append(.object(["role": .string("user"), "content": .string(joinedText(message.parts))]))
                result.append(contentsOf: toolMessages(message.parts))
            case .assistant:
                result.append(assistantMessage(message.parts))
            case .tool:
                result.append(contentsOf: toolMessages(message.parts))
            }
        }
        return result
    }

    private static func assistantMessage(_ parts: [ChatPart]) -> JSONValue {
        let calls: [JSONValue] = parts.compactMap { part in
            guard case .toolCall(let call) = part else {
                return nil
            }
            let arguments: String
            if case .object = call.arguments {
                arguments = JSONCoding.text(call.arguments)
            } else {
                arguments = "{}"
            }
            return .object([
                "id": .string(call.id),
                "type": .string("function"),
                "function": .object([
                    "name": .string(call.name),
                    "arguments": .string(arguments),
                ]),
            ])
        }
        let hasText = parts.contains { part in
            if case .text = part {
                return true
            }
            return false
        }
        var message: [String: JSONValue] = ["role": .string("assistant")]
        if hasText || calls.isEmpty {
            message["content"] = .string(joinedText(parts))
        } else {
            message["content"] = .null
        }
        if !calls.isEmpty {
            message["tool_calls"] = .array(calls)
        }
        return .object(message)
    }

    private static func toolMessages(_ parts: [ChatPart]) -> [JSONValue] {
        parts.compactMap { part in
            guard case .toolResult(let callID, let content, _, _) = part else {
                return nil
            }
            return .object([
                "role": .string("tool"),
                "tool_call_id": .string(callID),
                "content": .string(JSONCoding.text(content)),
            ])
        }
    }

    private static func joinedText(_ parts: [ChatPart]) -> String {
        parts.compactMap { part in
            if case .text(let text) = part {
                return text
            }
            return nil
        }
        .joined(separator: "\n")
    }
}

// MARK: - Ereignisse

/// Dekodiert den SSE-Strom von Chat Completions.
struct OpenAIStreamDecoder: ModelStreamDecoder {
    private struct PendingCall: Sendable {
        var id: String?
        var name: String?
        var arguments = ""
    }

    private let redactor: TextRedactor
    private var calls: [Int: PendingCall] = [:]
    private var finishReason: String?
    private(set) var isFinished = false

    init(redactor: TextRedactor) {
        self.redactor = redactor
    }

    mutating func consume(_ event: SSEEvent) throws(ModelProviderError) -> [ModelEvent] {
        if isFinished {
            return []
        }
        if event.data.trimmingCharacters(in: .whitespaces) == "[DONE]" {
            return complete()
        }
        guard let json = JSONCoding.decode(event.data) else {
            throw ModelProviderError.invalidResponse("Ereignis des Anbieters ist kein gültiges JSON")
        }
        if let error = json["error"] {
            throw streamError(error)
        }
        guard let choice = Self.firstChoice(json) else {
            return []
        }
        var events: [ModelEvent] = []
        if let delta = choice["delta"] {
            if let text = delta["content"]?.stringValue, !text.isEmpty {
                events.append(.textDelta(text))
            }
            for (position, item) in (delta["tool_calls"]?.arrayValue ?? []).enumerated() {
                let index = item["index"]?.intValue ?? position
                var call = calls[index] ?? PendingCall()
                if call.id == nil, let id = item["id"]?.stringValue, !id.isEmpty {
                    call.id = id
                }
                if call.name == nil, let name = item["function"]?["name"]?.stringValue, !name.isEmpty {
                    call.name = name
                }
                if let piece = item["function"]?["arguments"]?.stringValue {
                    call.arguments += piece
                }
                calls[index] = call
            }
        }
        if let reason = choice["finish_reason"]?.stringValue {
            finishReason = reason
        }
        return events
    }

    mutating func bodyEnded() throws(ModelProviderError) -> [ModelEvent] {
        guard finishReason != nil else {
            throw ModelProviderError.invalidResponse("Antwort endete ohne `[DONE]` und ohne `finish_reason`")
        }
        return complete()
    }

    /// Werkzeugaufrufe nach `index`, danach `.completed`.
    private mutating func complete() -> [ModelEvent] {
        var events: [ModelEvent] = calls.keys.sorted().compactMap { index in
            guard let call = calls[index] else {
                return nil
            }
            return .toolCall(ToolCall(
                id: call.id ?? "call_\(index)",
                name: call.name ?? "",
                arguments: JSONCoding.toolArguments(call.arguments)
            ))
        }
        isFinished = true
        events.append(.completed(stop: Self.stopReason(finishReason), opaque: nil))
        return events
    }

    private static func firstChoice(_ json: JSONValue) -> JSONValue? {
        guard let choices = json["choices"]?.arrayValue, !choices.isEmpty else {
            return nil
        }
        return choices.first { $0["index"]?.intValue == 0 } ?? choices.first
    }

    static func stopReason(_ reason: String?) -> StopReason {
        switch reason {
        case "stop":
            return .endTurn
        case "tool_calls":
            return .toolUse
        case "length":
            return .maxTokens
        case "content_filter":
            return .refusal
        case .some(let other):
            return .other(other)
        case .none:
            return .other("unknown")
        }
    }

    /// Fehlerobjekt mitten im Strom (`{"error": {...}}`).
    private func streamError(_ error: JSONValue) -> ModelProviderError {
        let type = error["type"]?.stringValue ?? error["code"]?.stringValue ?? ""
        let message = redactor.clean(error["message"]?.stringValue ?? error.stringValue ?? "")
        if let status = error["code"]?.intValue ?? error["status"]?.intValue, (400...599).contains(status) {
            return ProviderErrorMapping.status(status, message: message)
        }
        switch type {
        case "invalid_request_error":
            return .badRequest(message.isEmpty ? "Anfrage abgelehnt" : message)
        case "authentication_error", "permission_error", "invalid_api_key":
            return .unauthorized
        case "rate_limit_error", "rate_limit_exceeded", "insufficient_quota":
            return .rateLimited
        default:
            return .server(500)
        }
    }
}
