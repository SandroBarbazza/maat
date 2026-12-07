import Foundation
import MaatCore

/// Adapter für die Anthropic Messages API (L28). Das Geheimnis steht nur im Header
/// `x-api-key`.
struct AnthropicProvider: ModelProvider, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    static let apiVersion = "2026-10-21"
    static let messagesPath = "/v1/messages"
    static let modelsPath = "/v1/models"
    static let modelsQuery = "limit=100"

    private let config: ProviderConfig
    private let secret: ProviderSecret
    private let http: ProviderHTTP

    init(config: ProviderConfig, secret: String, transport: any HTTPTransport) {
        self.config = config
        let secret = ProviderSecret(value: secret)
        self.secret = secret
        self.http = ProviderHTTP(transport: transport, redactor: TextRedactor(secret: secret))
    }

    var description: String { "AnthropicProvider(\(config.name))" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [:]) }

    // MARK: ModelProvider

    func listModels() async throws -> [ModelInfo] {
        if Task.isCancelled {
            throw ModelProviderError.cancelled
        }
        let url = try Endpoint.url(base: config.baseURL, path: Self.modelsPath, query: Self.modelsQuery)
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
            let name = item["display_name"]?.stringValue ?? id
            return ModelInfo(id: id, displayName: name)
        }
    }

    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        let provider = self
        return ModelEventStream.make(redactor: http.redactor) { continuation in
            let urlRequest = try provider.makeStreamRequest(request)
            try await ModelEventStream.runSSE(
                request: urlRequest,
                http: provider.http,
                decoder: AnthropicStreamDecoder(redactor: provider.http.redactor),
                dispatchEachDataLine: false,
                continuation: continuation
            )
        }
    }

    // MARK: Anfrage

    private func applyHeaders(to request: inout URLRequest) {
        request.setValue(secret.value, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
    }

    func makeStreamRequest(_ request: ModelRequest) throws(ModelProviderError) -> URLRequest {
        let url = try Endpoint.url(base: config.baseURL, path: Self.messagesPath)
        let selection = ModelSelection(providerID: config.id, modelID: request.modelID)
        let body = AnthropicRequestBuilder.body(for: request, selection: selection)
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

enum AnthropicRequestBuilder {
    /// `model`, `max_tokens`, `stream`, `system`, `messages`, `tools` — sonst nichts
    /// (keine Sampling-Parameter, kein `tool_choice`, kein `thinking`, keine `fallbacks`).
    static func body(for request: ModelRequest, selection: ModelSelection) -> JSONValue {
        var body: [String: JSONValue] = [
            "model": .string(request.modelID),
            "max_tokens": .number(Double(request.maxOutputTokens)),
            "stream": .bool(true),
            "messages": .array(messages(request.messages, selection: selection)),
        ]
        if !request.system.isEmpty {
            body["system"] = .string(request.system)
        }
        if !request.tools.isEmpty {
            body["tools"] = .array(request.tools.map(tool))
        }
        return .object(body)
    }

    static func tool(_ spec: ToolSpec) -> JSONValue {
        .object([
            "name": .string(spec.name),
            "description": .string(spec.description),
            "input_schema": spec.inputSchema,
            "eager_input_streaming": .bool(true),
        ])
    }

    /// Wandelt den neutralen Verlauf um. Die Nachrichten bleiben in Reihenfolge; nur
    /// aufeinanderfolgende Werkzeugnachrichten werden zu einer `user`-Nachricht mit
    /// allen `tool_result`-Blöcken der Runde zusammengefasst.
    static func messages(_ history: [ChatMessage], selection: ModelSelection) -> [JSONValue] {
        var result: [JSONValue] = []
        var pendingResults: [JSONValue] = []

        func flushResults() {
            if !pendingResults.isEmpty {
                result.append(.object(["role": .string("user"), "content": .array(pendingResults)]))
                pendingResults.removeAll()
            }
        }

        for message in history {
            switch message.role {
            case .tool:
                pendingResults.append(contentsOf: message.parts.compactMap(toolResultBlock))
            case .user:
                flushResults()
                result.append(.object(["role": .string("user"), "content": .array(userBlocks(message.parts))]))
            case .assistant:
                flushResults()
                result.append(.object(["role": .string("assistant"), "content": .array(assistantBlocks(message, selection: selection))]))
            }
        }
        flushResults()
        return result
    }

    private static func userBlocks(_ parts: [ChatPart]) -> [JSONValue] {
        var blocks: [JSONValue] = []
        for part in parts {
            switch part {
            case .text(let text):
                blocks.append(textBlock(text))
            case .toolResult:
                if let block = toolResultBlock(part) {
                    blocks.append(block)
                }
            case .toolCall:
                break
            }
        }
        return withoutEmptyText(blocks)
    }

    /// Dieselbe Auswahl mit `opaque` → `opaque` unverändert; sonst neutrale Teile.
    private static func assistantBlocks(_ message: ChatMessage, selection: ModelSelection) -> [JSONValue] {
        if message.origin == selection,
           let opaque = message.opaque,
           case .array(let original)? = JSONCoding.decode(opaque) {
            return original
        }
        var blocks: [JSONValue] = []
        for part in message.parts {
            switch part {
            case .text(let text):
                blocks.append(textBlock(text))
            case .toolCall(let call):
                let input: JSONValue
                if case .object = call.arguments {
                    input = call.arguments
                } else {
                    input = .object([:])
                }
                blocks.append(.object([
                    "type": .string("tool_use"),
                    "id": .string(call.id),
                    "name": .string(call.name),
                    "input": input,
                ]))
            case .toolResult:
                break
            }
        }
        return withoutEmptyText(blocks)
    }

    private static func toolResultBlock(_ part: ChatPart) -> JSONValue? {
        guard case .toolResult(let callID, let content, let isError, _) = part else {
            return nil
        }
        var block: [String: JSONValue] = [
            "type": .string("tool_result"),
            "tool_use_id": .string(callID),
            "content": .string(JSONCoding.text(content)),
        ]
        if isError {
            block["is_error"] = .bool(true)
        }
        return .object(block)
    }

    private static func textBlock(_ text: String) -> JSONValue {
        .object(["type": .string("text"), "text": .string(text)])
    }

    /// Leere Textblöcke lehnt die API ab; sie entfallen, solange noch ein anderer Block bleibt.
    private static func withoutEmptyText(_ blocks: [JSONValue]) -> [JSONValue] {
        let filtered = blocks.filter { block in
            !(block["type"]?.stringValue == "text" && block["text"]?.stringValue == "")
        }
        return filtered.isEmpty ? blocks : filtered
    }
}

// MARK: - Ereignisse

/// Dekodiert den SSE-Strom der Messages API.
struct AnthropicStreamDecoder: ModelStreamDecoder {
    private enum Block: Sendable {
        case text(start: [String: JSONValue], text: String)
        case toolUse(start: [String: JSONValue], json: String, emitted: Bool)
        case thinking(start: [String: JSONValue], thinking: String, signature: String)
        case other(start: JSONValue)
    }

    private let redactor: TextRedactor
    private var blocks: [Int: Block] = [:]
    private var stopReason: String?
    private(set) var isFinished = false

    init(redactor: TextRedactor) {
        self.redactor = redactor
    }

    mutating func consume(_ event: SSEEvent) throws(ModelProviderError) -> [ModelEvent] {
        if isFinished {
            return []
        }
        guard let json = JSONCoding.decode(event.data) else {
            throw ModelProviderError.invalidResponse("Ereignis des Anbieters ist kein gültiges JSON")
        }
        let type = json["type"]?.stringValue ?? event.event ?? ""
        switch type {
        case "content_block_start":
            return startBlock(json)
        case "content_block_delta":
            return applyDelta(json)
        case "content_block_stop":
            return stopBlock(json)
        case "message_delta":
            if let reason = json["delta"]?["stop_reason"]?.stringValue {
                stopReason = reason
            }
            return []
        case "message_stop":
            return complete()
        case "error":
            throw error(from: json)
        default:
            // message_start, ping und künftige Ereignistypen.
            return []
        }
    }

    mutating func bodyEnded() throws(ModelProviderError) -> [ModelEvent] {
        throw ModelProviderError.invalidResponse("Antwort endete ohne `message_stop`")
    }

    private mutating func startBlock(_ json: JSONValue) -> [ModelEvent] {
        guard let index = json["index"]?.intValue, let block = json["content_block"] else {
            return []
        }
        let start = block.objectValue ?? [:]
        switch block["type"]?.stringValue {
        case "text":
            blocks[index] = .text(start: start, text: start["text"]?.stringValue ?? "")
        case "tool_use":
            blocks[index] = .toolUse(start: start, json: "", emitted: false)
        case "thinking":
            blocks[index] = .thinking(
                start: start,
                thinking: start["thinking"]?.stringValue ?? "",
                signature: start["signature"]?.stringValue ?? ""
            )
        default:
            blocks[index] = .other(start: block)
        }
        return []
    }

    private mutating func applyDelta(_ json: JSONValue) -> [ModelEvent] {
        guard let delta = json["delta"] else {
            return []
        }
        let index = json["index"]?.intValue
        let block = index.flatMap { blocks[$0] }
        switch delta["type"]?.stringValue {
        case "text_delta":
            guard let text = delta["text"]?.stringValue else {
                return []
            }
            if let index, case .text(let start, let collected)? = block {
                blocks[index] = .text(start: start, text: collected + text)
            }
            return [.textDelta(text)]
        case "input_json_delta":
            if let index, let part = delta["partial_json"]?.stringValue,
               case .toolUse(let start, let collected, let emitted)? = block {
                blocks[index] = .toolUse(start: start, json: collected + part, emitted: emitted)
            }
            return []
        case "thinking_delta":
            if let index, let part = delta["thinking"]?.stringValue,
               case .thinking(let start, let thinking, let signature)? = block {
                blocks[index] = .thinking(start: start, thinking: thinking + part, signature: signature)
            }
            return []
        case "signature_delta":
            if let index, let part = delta["signature"]?.stringValue,
               case .thinking(let start, let thinking, let signature)? = block {
                blocks[index] = .thinking(start: start, thinking: thinking, signature: signature + part)
            }
            return []
        default:
            return []
        }
    }

    private mutating func stopBlock(_ json: JSONValue) -> [ModelEvent] {
        guard let index = json["index"]?.intValue else {
            return []
        }
        return emitToolCall(at: index).map { [$0] } ?? []
    }

    private mutating func emitToolCall(at index: Int) -> ModelEvent? {
        guard case .toolUse(let start, let collected, let emitted)? = blocks[index], !emitted else {
            return nil
        }
        blocks[index] = .toolUse(start: start, json: collected, emitted: true)
        return .toolCall(ToolCall(
            id: start["id"]?.stringValue ?? "",
            name: start["name"]?.stringValue ?? "",
            arguments: JSONCoding.toolArguments(collected)
        ))
    }

    private mutating func complete() -> [ModelEvent] {
        var events: [ModelEvent] = []
        for index in blocks.keys.sorted() {
            if let event = emitToolCall(at: index) {
                events.append(event)
            }
        }
        isFinished = true
        events.append(.completed(stop: Self.stopReason(stopReason), opaque: opaque()))
        return events
    }

    /// Alle Inhaltsblöcke in Reihenfolge, in der Form, die die API zurückerwartet.
    private func opaque() -> Data? {
        let content: [JSONValue] = blocks.keys.sorted().compactMap { index in
            guard let block = blocks[index] else {
                return nil
            }
            switch block {
            case .text(var start, let text):
                start["text"] = .string(text)
                return .object(start)
            case .toolUse(var start, let json, _):
                let input = JSONCoding.toolArguments(json)
                if case .object = input {
                    start["input"] = input
                } else {
                    start["input"] = .object([:])
                }
                return .object(start)
            case .thinking(var start, let thinking, let signature):
                start["thinking"] = .string(thinking)
                start["signature"] = .string(signature)
                return .object(start)
            case .other(let start):
                return start
            }
        }
        return try? JSONCoding.encode(.array(content))
    }

    static func stopReason(_ reason: String?) -> StopReason {
        switch reason {
        case "end_turn":
            return .endTurn
        case "tool_use":
            return .toolUse
        case "max_tokens":
            return .maxTokens
        case "refusal":
            return .refusal
        case .some(let other):
            return .other(other)
        case .none:
            return .other("unknown")
        }
    }

    /// `error`-Ereignis nach Typ; der Fehlertext des Dienstes wird bereinigt.
    func error(from json: JSONValue) -> ModelProviderError {
        let type = json["error"]?["type"]?.stringValue ?? ""
        let message = redactor.clean(json["error"]?["message"]?.stringValue ?? "")
        switch type {
        case "authentication_error", "permission_error":
            return .unauthorized
        case "rate_limit_error":
            return .rateLimited
        case "invalid_request_error", "not_found_error", "request_too_large":
            return .badRequest(message.isEmpty ? "Anfrage abgelehnt (\(type))" : message)
        case "overloaded_error":
            return .server(529)
        default:
            return .server(500)
        }
    }
}
