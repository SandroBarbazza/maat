import Foundation
import Testing
import MaatCore
import MaatProviders

// Hilfstypen der Tests von v1/WP_0017. Kein Test erzeugt `URLSessionTransport`; das Netz ist nur über
// `WP0017Transport` sichtbar. Alle Schlüssel sind erfunden.

// MARK: - Warten mit Frist

enum WP0017Wait {
    /// Frist für jedes Warten; grosszügig, weil mehrere Builds parallel laufen.
    static let timeout: Duration = .seconds(10)
    static let pollInterval: Duration = .milliseconds(5)
}

/// Thread-sicherer Briefkasten. Warten fragt den Zustand mit Frist ab; es gibt keinen Strom mit mehreren
/// Konsumenten und kein nicht abbrechbares Warten.
final class WP0017Signal<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Value] = []

    init() {}

    func send(_ value: Value) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return values.count
    }

    private func take() -> Value? {
        lock.lock()
        defer { lock.unlock() }
        return values.isEmpty ? nil : values.removeFirst()
    }

    /// Nächster Wert oder `nil` nach Ablauf der Frist.
    func next(timeout: Duration = WP0017Wait.timeout) async -> Value? {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if let value = take() { return value }
            try? await Task.sleep(for: WP0017Wait.pollInterval)
        }
        return take()
    }
}

// MARK: - Transport-Double

/// Aufgezeichnete Anfrage: Methode, URL, Header, Körper.
struct WP0017RecordedRequest: Sendable {
    var method: String?
    var url: URL?
    var headers: [String: String]
    var body: Data?

    /// Header ohne Beachtung der Gross- und Kleinschreibung des Namens.
    func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    var headerNames: [String] { Array(headers.keys) }

    /// Körper als JSON-Wert (strukturell, Reihenfolge der Schlüssel und Leerraum sind frei).
    func json() throws -> WP0017JSON {
        let data = try #require(body, "Anfrage ohne Körper")
        return WP0017JSON(try JSONDecoder().decode(JSONValue.self, from: data))
    }

    var bodyText: String {
        body.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

enum WP0017Ending: Sendable {
    /// Körper endet regulär.
    case finish
    /// Körper endet mit diesem Fehler.
    case fail(any Error)
    /// Körper bleibt offen, bis der Leser aufhört.
    case holdOpen
}

/// Geskriptete Antwort des Doubles.
struct WP0017Reply: Sendable {
    var status: Int = 200
    var headers: [String: String] = [:]
    var chunks: [Data] = []
    var ending: WP0017Ending = .finish
    /// `send` wirft diesen Fehler, statt zu antworten.
    var sendError: (any Error)? = nil
    /// `send` wartet, bis der Task abgebrochen wird, und wirft dann `CancellationError`.
    var holdSend: Bool = false

    static func sse(_ text: String, cut: WP0017Cut = .whole, status: Int = 200,
                    ending: WP0017Ending = .finish) -> WP0017Reply {
        WP0017Reply(status: status, headers: ["Content-Type": "text/event-stream"],
                    chunks: WP0017Cut.split(Data(text.utf8), cut), ending: ending)
    }

    static func json(_ text: String, status: Int = 200) -> WP0017Reply {
        WP0017Reply(status: status, headers: ["Content-Type": "application/json"],
                    chunks: WP0017Cut.split(Data(text.utf8), .sevenBytes))
    }

    static func failing(_ error: any Error) -> WP0017Reply {
        WP0017Reply(sendError: error)
    }

    static var hanging: WP0017Reply {
        WP0017Reply(holdSend: true)
    }
}

/// Double für `HTTPTransport`: zeichnet jede Anfrage auf und spielt geskriptete Antworten ab.
/// Ist die Liste erschöpft, wird die letzte Antwort wiederholt.
final class WP0017Transport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [WP0017Reply]
    private var recorded: [WP0017RecordedRequest] = []

    /// Ein Wert je Aufruf von `send`.
    let sendStarted = WP0017Signal<Void>()
    /// Ein Wert, wenn ein wartendes `send` durch Abbruch endet.
    let sendCancelled = WP0017Signal<Void>()
    /// Ein Wert, wenn ein Antwortkörper beendet wird (regulär, mit Fehler oder weil der Leser aufhört).
    let bodyTerminated = WP0017Signal<Void>()

    init(_ replies: WP0017Reply...) {
        self.replies = replies.isEmpty ? [WP0017Reply()] : replies
    }

    var requests: [WP0017RecordedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func send(_ request: URLRequest) async throws -> HTTPTransportResponse {
        let record = WP0017RecordedRequest(
            method: request.httpMethod,
            url: request.url,
            headers: request.allHTTPHeaderFields ?? [:],
            body: request.httpBody ?? Self.read(request.httpBodyStream)
        )
        let reply = lock.withLock {
            recorded.append(record)
            return replies.count > 1 ? replies.removeFirst() : replies[0]
        }
        sendStarted.send(())

        if reply.holdSend {
            do {
                try await Task.sleep(for: .seconds(300))
            } catch {
                sendCancelled.send(())
                throw CancellationError()
            }
            throw CancellationError()
        }
        if let error = reply.sendError {
            throw error
        }

        let (stream, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
        let terminated = bodyTerminated
        continuation.onTermination = { _ in terminated.send(()) }
        for chunk in reply.chunks {
            continuation.yield(chunk)
        }
        switch reply.ending {
        case .finish:
            continuation.finish()
        case .fail(let error):
            continuation.finish(throwing: error)
        case .holdOpen:
            break
        }
        return HTTPTransportResponse(status: reply.status, headers: reply.headers, body: stream)
    }

    private static func read(_ stream: InputStream?) -> Data? {
        guard let stream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

// MARK: - Stückelung

/// Wie ein Byte-Strom in Stücke geschnitten wird.
enum WP0017Cut: String, CaseIterable, Sendable {
    case whole
    case everyByte
    case twoBytes
    case sevenBytes
    /// Schnitte in jeder UTF-8-Sequenz, innerhalb jedes `data:` und zwischen den Zeichen jeder Leerzeile.
    case critical

    static func split(_ data: Data, _ cut: WP0017Cut) -> [Data] {
        let bytes = [UInt8](data)
        guard !bytes.isEmpty else { return [] }
        switch cut {
        case .whole:
            return [data]
        case .everyByte:
            return bytes.map { Data([$0]) }
        case .twoBytes:
            return fixed(bytes, 2)
        case .sevenBytes:
            return fixed(bytes, 7)
        case .critical:
            var offsets = Set<Int>()
            let dataToken = Array("data:".utf8)
            for index in bytes.indices {
                if bytes[index] >= 0xC0 { offsets.insert(index + 1) }                        // nach dem Startbyte
                if index + 1 < bytes.count, bytes[index] == 0x0A, bytes[index + 1] == 0x0A {  // Leerzeile
                    offsets.insert(index + 1)
                }
                if index + dataToken.count <= bytes.count, Array(bytes[index..<index + dataToken.count]) == dataToken {
                    offsets.insert(index + 3)                                                 // "dat|a:"
                }
            }
            var result: [Data] = []
            var start = 0
            for offset in offsets.sorted() where offset > start && offset < bytes.count {
                result.append(Data(bytes[start..<offset]))
                start = offset
            }
            result.append(Data(bytes[start...]))
            return result
        }
    }

    private static func fixed(_ bytes: [UInt8], _ size: Int) -> [Data] {
        stride(from: 0, to: bytes.count, by: size).map { Data(bytes[$0..<min($0 + size, bytes.count)]) }
    }
}

// MARK: - JSON

/// Lesender Zugriff auf einen JSON-Wert für strukturelle Vergleiche.
struct WP0017JSON: Equatable, Sendable {
    let value: JSONValue?

    init(_ value: JSONValue?) { self.value = value }

    static func parse(_ text: String?) -> WP0017JSON {
        guard let text, let value = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) else {
            return WP0017JSON(nil)
        }
        return WP0017JSON(value)
    }

    static func parse(_ data: Data?) -> WP0017JSON {
        guard let data, let value = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return WP0017JSON(nil)
        }
        return WP0017JSON(value)
    }

    subscript(key: String) -> WP0017JSON {
        if case .object(let object)? = value { return WP0017JSON(object[key]) }
        return WP0017JSON(nil)
    }

    subscript(index: Int) -> WP0017JSON {
        if case .array(let array)? = value, array.indices.contains(index) { return WP0017JSON(array[index]) }
        return WP0017JSON(nil)
    }

    var exists: Bool { value != nil }
    var isNull: Bool { value == .null }

    var string: String? {
        if case .string(let text)? = value { return text }
        return nil
    }

    var bool: Bool? {
        if case .bool(let flag)? = value { return flag }
        return nil
    }

    var number: Double? {
        if case .number(let number)? = value { return number }
        return nil
    }

    var array: [WP0017JSON]? {
        if case .array(let array)? = value { return array.map(WP0017JSON.init) }
        return nil
    }

    var keys: Set<String>? {
        if case .object(let object)? = value { return Set(object.keys) }
        return nil
    }

    /// Text eines Feldes, das als Zeichenkette oder als Liste von Textblöcken (`type: "text"`) vorliegt.
    var flattenedText: String? {
        if let string { return string }
        guard let array else { return nil }
        let texts = array.compactMap { $0["text"].string }
        return texts.isEmpty ? nil : texts.joined()
    }
}

// MARK: - Ereignisse

/// Ergebnis eines vollständig gelesenen Stroms.
struct WP0017Collected: Sendable {
    var events: [ModelEvent]
    var error: (any Error)?

    var providerError: ModelProviderError? { error as? ModelProviderError }

    var normalized: [WP0017Event] { events.map(WP0017Event.init) }
}

/// Ereignis mit strukturell gelesenem `opaque`, damit Schlüsselreihenfolge keine Rolle spielt.
enum WP0017Event: Equatable, Sendable {
    case text(String)
    case tool(ToolCall)
    case completed(StopReason, opaque: JSONValue?, opaquePresent: Bool)

    init(_ event: ModelEvent) {
        switch event {
        case .textDelta(let text):
            self = .text(text)
        case .toolCall(let call):
            self = .tool(call)
        case .completed(let stop, let opaque):
            self = .completed(stop, opaque: WP0017JSON.parse(opaque).value, opaquePresent: opaque != nil)
        }
    }

    var isCompleted: Bool {
        if case .completed = self { return true }
        return false
    }
}

enum WP0017Stream {
    /// Liest den Strom bis zum Ende; `nil` und ein Testfehler nach Ablauf der Frist.
    static func collect(
        _ stream: AsyncThrowingStream<ModelEvent, any Error>,
        timeout: Duration = WP0017Wait.timeout,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async -> WP0017Collected? {
        let result = WP0017Signal<WP0017Collected>()
        let reader = Task {
            var events: [ModelEvent] = []
            do {
                for try await event in stream {
                    events.append(event)
                }
                result.send(WP0017Collected(events: events, error: nil))
            } catch {
                result.send(WP0017Collected(events: events, error: error))
            }
        }
        if let collected = await result.next(timeout: timeout) {
            return collected
        }
        reader.cancel()
        Issue.record("Strom endet nicht innerhalb der Frist", sourceLocation: sourceLocation)
        return nil
    }

    /// Fehler eines asynchronen Aufrufs mit Frist; `nil`, wenn kein Fehler geworfen wurde.
    static func failure<T: Sendable>(
        timeout: Duration = WP0017Wait.timeout,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ body: @escaping @Sendable () async throws -> T
    ) async -> (any Error)? {
        let result = WP0017Signal<Result<T, any Error>>()
        let task = Task {
            do { result.send(.success(try await body())) } catch { result.send(.failure(error)) }
        }
        guard let outcome = await result.next(timeout: timeout) else {
            task.cancel()
            Issue.record("Aufruf kehrt nicht innerhalb der Frist zurück", sourceLocation: sourceLocation)
            return nil
        }
        if case .failure(let error) = outcome { return error }
        return nil
    }

    /// Wert eines asynchronen Aufrufs mit Frist; Fehler werden geworfen.
    static func value<T: Sendable>(
        timeout: Duration = WP0017Wait.timeout,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ body: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let result = WP0017Signal<Result<T, any Error>>()
        let task = Task {
            do { result.send(.success(try await body())) } catch { result.send(.failure(error)) }
        }
        guard let outcome = await result.next(timeout: timeout) else {
            task.cancel()
            Issue.record("Aufruf kehrt nicht innerhalb der Frist zurück", sourceLocation: sourceLocation)
            throw WP0017TimeoutError()
        }
        return try outcome.get()
    }
}

struct WP0017TimeoutError: Error {}

// MARK: - Sicherheit

enum WP0017Secrecy {
    /// Kein Text, den ein Protokoll ausgeben könnte, enthält das Geheimnis.
    static func expectNoSecret(
        in error: (any Error)?,
        _ secret: String = WP0017Fixture.key,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard let error else { return }
        let nsError = error as NSError
        let texts = [
            String(describing: error),
            String(reflecting: error),
            "\(error)",
            error.localizedDescription,
            nsError.description,
            nsError.debugDescription,
            "\(nsError.userInfo)",
            nsError.localizedFailureReason ?? "",
            nsError.localizedRecoverySuggestion ?? "",
        ]
        let leaks = texts.filter { $0.contains(secret) }.count
        #expect(leaks == 0, "Fehlerbeschreibung enthält das Geheimnis", sourceLocation: sourceLocation)
    }
}

// MARK: - Testdaten

enum WP0017Fixture {
    /// Erfundener Schlüssel; kein echtes Schlüsselformat.
    static let key = "wp0017-test-key-geheim"
    static let modelID = "wp0017-modell"
    static let system = "WP0017 Systemtext: plane mit maat."
    static let anthropicBase = "https://wp0017-anthropic.invalid"
    static let openAIBase = "http://wp0017-pc.local:11434/v1"
    static let conversationID = MaatID()

    static func anthropicConfig(id: MaatID = MaatID()) throws -> ProviderConfig {
        ProviderConfig(id: id, kind: .anthropic, name: "WP0017 Anthropic",
                       baseURL: try #require(URL(string: anthropicBase)),
                       credentialAccount: "wp0017.konto.anthropic", defaultModelID: modelID)
    }

    static func openAIConfig(base: String = openAIBase, id: MaatID = MaatID()) throws -> ProviderConfig {
        ProviderConfig(id: id, kind: .openAICompatible, name: "WP0017 PC",
                       baseURL: try #require(URL(string: base)),
                       credentialAccount: "wp0017.konto.pc", defaultModelID: modelID)
    }

    static func anthropic(_ transport: WP0017Transport, config: ProviderConfig? = nil) throws -> any ModelProvider {
        try ProviderFactory(transport: transport).make(try config ?? anthropicConfig(), secret: key)
    }

    static func openAI(_ transport: WP0017Transport, secret: String? = key,
                       config: ProviderConfig? = nil) throws -> any ModelProvider {
        try ProviderFactory(transport: transport).make(try config ?? openAIConfig(), secret: secret)
    }

    static let agendaSchema: JSONValue = .object([
        "type": .string("object"),
        "properties": .object([
            "von": .object(["type": .string("string"), "description": .string("Tag im Format JJJJ-MM-TT")]),
            "tage": .object(["type": .string("integer")]),
        ]),
        "required": .array([.string("von")]),
    ])

    static var agendaTool: ToolSpec {
        ToolSpec(name: "maat_agenda", description: "WP0017 Agenda lesen", inputSchema: agendaSchema,
                 isWrite: false, requires: [.readEvents])
    }

    static var areasTool: ToolSpec {
        ToolSpec(name: "maat_bereiche", description: "WP0017 Bereiche lesen",
                 inputSchema: .object(["type": .string("object"), "properties": .object([:])]),
                 isWrite: false, requires: [.readAreas])
    }

    static let callA = ToolCall(id: "toolu_wp0017_a", name: "maat_agenda",
                                arguments: .object(["von": .string("2026-12-07"), "tage": .number(3)]))
    static let callB = ToolCall(id: "toolu_wp0017_b", name: "maat_bereiche", arguments: .object([:]))
    static let resultA: JSONValue = .object(["frei": .array([.string("10:00"), .string("14:30")])])
    static let resultB: JSONValue = .string("WP0017 nicht freigegeben")

    static func message(_ role: ChatRole, _ parts: [ChatPart], index: Int,
                        origin: ModelSelection? = nil, opaque: Data? = nil) -> ChatMessage {
        ChatMessage(id: MaatID(), conversationID: conversationID, index: index, role: role, parts: parts,
                    origin: origin, opaque: opaque)
    }

    static func userText(_ text: String = "WP0017 Nutzerfrage: Wann habe ich Zeit?", index: Int = 0) -> ChatMessage {
        message(.user, [.text(text)], index: index)
    }

    static func request(_ messages: [ChatMessage]? = nil, tools: [ToolSpec]? = nil) -> ModelRequest {
        ModelRequest(modelID: modelID, system: system, messages: messages ?? [userText()],
                     tools: tools ?? [agendaTool, areasTool], maxOutputTokens: 4096)
    }

    /// Ein synthetisches `opaque` mit Denkblock samt Signatur, Text, Werkzeugaufruf und unbekanntem Blocktyp.
    static let opaqueBlocks = #"""
    [{"type":"thinking","thinking":"","signature":"wp0017-signatur-alt"},
     {"type":"text","text":"WP0017 Ich schaue nach."},
     {"type":"tool_use","id":"toolu_wp0017_a","name":"maat_agenda","input":{"von":"2026-12-07","tage":3}},
     {"type":"wp0017_neuer_block","inhalt":{"marke":"wp0017-opaque-marke","liste":[1,2]}}]
    """#
}

// MARK: - SSE-Bausteine

enum WP0017SSE {
    static func event(_ name: String, _ data: String) -> String {
        "event: \(name)\ndata: \(data)\n\n"
    }

    static func data(_ data: String) -> String {
        "data: \(data)\n\n"
    }

    // Anthropic Messages API (Formate nach Skill `claude-api`, curl/examples.md und streaming.md).

    static let messageStart = event("message_start",
        #"{"type":"message_start","message":{"id":"msg_wp0017","type":"message","role":"assistant","content":[],"model":"wp0017-modell","stop_reason":null}}"#)
    static let ping = event("ping", #"{"type":"ping"}"#)
    static let messageStop = event("message_stop", #"{"type":"message_stop"}"#)

    static func blockStart(_ index: Int, _ block: String) -> String {
        event("content_block_start", #"{"type":"content_block_start","index":\#(index),"content_block":\#(block)}"#)
    }

    static func textDelta(_ index: Int, _ text: String) -> String {
        event("content_block_delta",
              #"{"type":"content_block_delta","index":\#(index),"delta":{"type":"text_delta","text":\#(quoted(text))}}"#)
    }

    static func jsonDelta(_ index: Int, _ partial: String) -> String {
        event("content_block_delta",
              #"{"type":"content_block_delta","index":\#(index),"delta":{"type":"input_json_delta","partial_json":\#(quoted(partial))}}"#)
    }

    static func thinkingDelta(_ index: Int, _ text: String) -> String {
        event("content_block_delta",
              #"{"type":"content_block_delta","index":\#(index),"delta":{"type":"thinking_delta","thinking":\#(quoted(text))}}"#)
    }

    static func signatureDelta(_ index: Int, _ signature: String) -> String {
        event("content_block_delta",
              #"{"type":"content_block_delta","index":\#(index),"delta":{"type":"signature_delta","signature":\#(quoted(signature))}}"#)
    }

    static func blockStop(_ index: Int) -> String {
        event("content_block_stop", #"{"type":"content_block_stop","index":\#(index)}"#)
    }

    static func messageDelta(_ stopReason: String) -> String {
        event("message_delta",
              #"{"type":"message_delta","delta":{"stop_reason":\#(quoted(stopReason))},"usage":{"output_tokens":12}}"#)
    }

    static func errorEvent(type: String, message: String) -> String {
        event("error", #"{"type":"error","error":{"type":\#(quoted(type)),"message":\#(quoted(message))}}"#)
    }

    static func textBlockStart(_ index: Int) -> String { blockStart(index, #"{"type":"text","text":""}"#) }

    static func toolBlockStart(_ index: Int, id: String, name: String) -> String {
        blockStart(index, #"{"type":"tool_use","id":\#(quoted(id)),"name":\#(quoted(name)),"input":{}}"#)
    }

    /// Einfache Antwort: ein Textblock, ein `stop_reason`.
    static func anthropicText(_ pieces: [String], stopReason: String = "end_turn") -> String {
        messageStart + textBlockStart(0) + pieces.map { textDelta(0, $0) }.joined() + blockStop(0)
            + messageDelta(stopReason) + messageStop
    }

    // OpenAI-kompatible Chat Completions.

    static func chunk(_ delta: String, finish: String? = nil) -> String {
        let finishJSON = finish.map(quoted) ?? "null"
        return data(#"{"id":"chatcmpl-wp0017","object":"chat.completion.chunk","created":1,"model":"wp0017-modell","choices":[{"index":0,"delta":\#(delta),"finish_reason":\#(finishJSON)}]}"#)
    }

    static func contentChunk(_ text: String) -> String { chunk(#"{"content":\#(quoted(text))}"#) }

    static func toolStartChunk(index: Int, id: String, name: String) -> String {
        chunk(#"{"tool_calls":[{"index":\#(index),"id":\#(quoted(id)),"type":"function","function":{"name":\#(quoted(name)),"arguments":""}}]}"#)
    }

    static func toolArgsChunk(index: Int, _ piece: String) -> String {
        chunk(#"{"tool_calls":[{"index":\#(index),"function":{"arguments":\#(quoted(piece))}}]}"#)
    }

    static func finishChunk(_ reason: String) -> String { chunk("{}", finish: reason) }

    static let done = data("[DONE]")

    static func openAIText(_ pieces: [String], finish: String = "stop") -> String {
        chunk(#"{"role":"assistant"}"#) + pieces.map(contentChunk).joined() + finishChunk(finish) + done
    }

    /// JSON-Zeichenkette mit Anführungszeichen.
    static func quoted(_ text: String) -> String {
        let data = (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
