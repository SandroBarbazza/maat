import Foundation
import MaatCore

// MARK: - Geheimnis

/// Hält ein Geheimnis so, dass weder `description`, `debugDescription` noch `Mirror`/`dump`
/// den Wert zeigen.
struct ProviderSecret: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let value: String

    var description: String { "<geheim>" }
    var debugDescription: String { "<geheim>" }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// Die einzige Stelle, durch die Text von aussen (Fehlertext eines Dienstes,
/// Beschreibung eines Transportfehlers) in einen Fehler gelangt: ersetzt jedes Vorkommen
/// des Geheimnisses und kürzt auf eine feste Länge.
struct TextRedactor: Sendable {
    static let maxLength = 300
    static let mask = "***"

    let secret: ProviderSecret?

    func clean(_ text: String) -> String {
        var result = text
        if let secret = secret?.value, !secret.isEmpty {
            var rounds = 0
            while result.contains(secret) {
                rounds += 1
                if rounds > 8 {
                    return "(Text entfernt)"
                }
                result = result.replacingOccurrences(of: secret, with: Self.mask)
            }
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.count > Self.maxLength {
            result = String(result.prefix(Self.maxLength)) + "…"
        }
        return result
    }
}

// MARK: - JSON

extension JSONValue {
    subscript(key: String) -> JSONValue? {
        if case .object(let object) = self {
            return object[key]
        }
        return nil
    }

    var stringValue: String? {
        if case .string(let text) = self {
            return text
        }
        return nil
    }

    var intValue: Int? {
        if case .number(let number) = self {
            return Int(exactly: number)
        }
        return nil
    }

    var arrayValue: [JSONValue]? {
        if case .array(let array) = self {
            return array
        }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let object) = self {
            return object
        }
        return nil
    }
}

enum JSONCoding {
    /// Kodiert deterministisch (sortierte Schlüssel, `/` unmaskiert).
    static func encode(_ value: JSONValue) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    /// JSON-Text eines Werts; bei einem (nicht erwarteten) Kodierfehler `null`.
    static func text(_ value: JSONValue) -> String {
        guard let data = try? encode(value) else {
            return "null"
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func decode(_ data: Data) -> JSONValue? {
        try? JSONDecoder().decode(JSONValue.self, from: data)
    }

    static func decode(_ text: String) -> JSONValue? {
        decode(Data(text.utf8))
    }

    /// Werkzeugargumente aus gesammeltem JSON-Text: leer → leeres Objekt;
    /// nicht lesbar → `.null`.
    static func toolArguments(_ text: String) -> JSONValue {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .object([:])
        }
        return decode(text) ?? .null
    }
}

// MARK: - URLs

enum Endpoint {
    /// Hängt `path` an die Basis-URL an. Mit oder ohne abschliessenden Schrägstrich
    /// ergibt sich dieselbe URL; ein Pfad in der Basis (z. B. `/v1`) bleibt erhalten.
    static func url(base: URL, path: String, query: String? = nil) throws(ModelProviderError) -> URL {
        var text = base.absoluteString
        while text.hasSuffix("/") {
            text.removeLast()
        }
        text += path
        if let query {
            text += "?" + query
        }
        guard let url = URL(string: text), url.scheme != nil, url.host != nil else {
            throw ModelProviderError.badRequest("Ungültige Basis-URL des Anbieters")
        }
        return url
    }
}

// MARK: - Fehlerabbildung

enum ProviderErrorMapping {
    /// HTTP-Status ausserhalb 2xx → Fehler. `message` ist bereits bereinigt.
    static func status(_ status: Int, message: String?) -> ModelProviderError {
        switch status {
        case 401, 403:
            return .unauthorized
        case 429:
            return .rateLimited
        case 400...499:
            if let message, !message.isEmpty {
                return .badRequest(message)
            }
            return .badRequest("Anfrage abgelehnt (HTTP \(status))")
        case 500...599:
            return .server(status)
        default:
            return .invalidResponse("Unerwartete Antwort (HTTP \(status))")
        }
    }

    /// Fehlertext aus einem Fehlerkörper: `error.message` (Anthropic, OpenAI),
    /// `error` als Text oder `message` auf oberster Ebene.
    static func serviceMessage(in body: JSONValue?) -> String? {
        guard let body else {
            return nil
        }
        if let error = body["error"] {
            if let message = error["message"]?.stringValue {
                return message
            }
            if let message = error.stringValue {
                return message
            }
        }
        return body["message"]?.stringValue
    }

    /// Jeder Fehler aus Transport, Körper oder Ablauf → `ModelProviderError`.
    static func map(_ error: any Error, redactor: TextRedactor) -> ModelProviderError {
        if let error = error as? ModelProviderError {
            return error
        }
        if error is CancellationError {
            return .cancelled
        }
        if let urlError = error as? URLError {
            if urlError.code == .cancelled {
                return .cancelled
            }
            if Task.isCancelled {
                return .cancelled
            }
            let detail = redactor.clean(urlError.localizedDescription)
            return .unreachable("Keine Verbindung zum Anbieter (URLError \(urlError.code.rawValue)): \(detail)")
        }
        if Task.isCancelled {
            return .cancelled
        }
        let detail = redactor.clean((error as NSError).localizedDescription)
        return .unreachable("Keine Verbindung zum Anbieter: \(detail)")
    }
}

// MARK: - HTTP

/// Gemeinsamer Ablauf für Anfragen beider Adapter. Wirft nur `ModelProviderError`.
struct ProviderHTTP: Sendable {
    static let errorBodyLimit = 64 * 1024
    static let listBodyLimit = 8 * 1024 * 1024

    let transport: any HTTPTransport
    let redactor: TextRedactor

    /// Sendet die Anfrage. Bei 2xx liefert sie den Körper als Strom, sonst wirft sie den
    /// abgebildeten Fehler (der Fehlerkörper kommt über denselben Strom).
    func open(_ request: URLRequest) async throws(ModelProviderError) -> AsyncThrowingStream<Data, any Error> {
        let response: HTTPTransportResponse
        do {
            response = try await transport.send(request)
        } catch {
            throw ProviderErrorMapping.map(error, redactor: redactor)
        }
        if Task.isCancelled {
            throw ModelProviderError.cancelled
        }
        guard (200...299).contains(response.status) else {
            let body = try await collect(response.body, limit: Self.errorBodyLimit, tolerateFailure: true)
            let message = ProviderErrorMapping.serviceMessage(in: JSONCoding.decode(body)).map(redactor.clean)
            throw ProviderErrorMapping.status(response.status, message: message)
        }
        return response.body
    }

    /// Liest einen Körper bis `limit` Bytes. Mit `tolerateFailure` führt ein
    /// Transportfehler beim Lesen nur zum Abbruch des Lesens (Fehlerkörper sind optional);
    /// ein Abbruch des Tasks wirft immer `cancelled`.
    func collect(
        _ body: AsyncThrowingStream<Data, any Error>,
        limit: Int,
        tolerateFailure: Bool = false
    ) async throws(ModelProviderError) -> Data {
        var data = Data()
        do {
            for try await chunk in body {
                data.append(chunk)
                if data.count >= limit {
                    break
                }
            }
        } catch {
            let mapped = ProviderErrorMapping.map(error, redactor: redactor)
            if mapped == .cancelled || !tolerateFailure {
                throw mapped
            }
        }
        if Task.isCancelled {
            throw ModelProviderError.cancelled
        }
        return data
    }

    /// GET einer JSON-Liste (Modellliste).
    func getJSON(_ request: URLRequest) async throws(ModelProviderError) -> JSONValue {
        let body = try await open(request)
        let data = try await collect(body, limit: Self.listBodyLimit)
        guard let json = JSONCoding.decode(data) else {
            throw ModelProviderError.invalidResponse("Antwort des Anbieters ist kein gültiges JSON")
        }
        return json
    }
}

// MARK: - Ereignisstrom

/// Dekodiert die SSE-Ereignisse eines Anbieters in `ModelEvent`s.
protocol ModelStreamDecoder: Sendable {
    /// Wahr, sobald `.completed` ausgegeben wurde; danach wird nichts mehr gelesen.
    var isFinished: Bool { get }
    mutating func consume(_ event: SSEEvent) throws(ModelProviderError) -> [ModelEvent]
    /// Der Körper endete, ohne dass `isFinished` wahr wurde.
    mutating func bodyEnded() throws(ModelProviderError) -> [ModelEvent]
}

enum ModelEventStream {
    typealias Continuation = AsyncThrowingStream<ModelEvent, any Error>.Continuation

    /// Baut den öffentlichen Strom. Die Arbeit läuft in einem eigenen Task, der beim
    /// Ende des Stroms (Abbruch, Ende der Iteration, Freigabe) abgebrochen wird; damit
    /// werden ein laufendes `send` und das Lesen des Körpers beendet. Bricht der Task
    /// des Konsumenten ab, während er auf ein Ereignis wartet, endet der Strom mit
    /// `ModelProviderError.cancelled`.
    static func make(
        redactor: TextRedactor,
        work: @escaping @Sendable (Continuation) async throws -> Void
    ) -> AsyncThrowingStream<ModelEvent, any Error> {
        let pump = EventPump(redactor: redactor, work: work)
        return AsyncThrowingStream(unfolding: {
            try await pump.next()
        })
    }

    /// Standardablauf für SSE: Anfrage öffnen, Körper stückweise zerlegen, Ereignisse
    /// sofort weitergeben.
    static func runSSE<Decoder: ModelStreamDecoder>(
        request: URLRequest,
        http: ProviderHTTP,
        decoder initial: Decoder,
        dispatchEachDataLine: Bool,
        continuation: Continuation
    ) async throws(ModelProviderError) {
        var decoder = initial
        var parser = SSEParser(dispatchEachDataLine: dispatchEachDataLine)
        let body = try await http.open(request)

        func deliver(_ events: [SSEEvent]) throws(ModelProviderError) -> Bool {
            for event in events {
                for modelEvent in try decoder.consume(event) {
                    if case .terminated = continuation.yield(modelEvent) {
                        throw ModelProviderError.cancelled
                    }
                }
                if decoder.isFinished {
                    return true
                }
            }
            return false
        }

        do {
            for try await chunk in body {
                if try deliver(parser.feed(chunk)) {
                    return
                }
                if Task.isCancelled {
                    throw ModelProviderError.cancelled
                }
            }
        } catch {
            throw ProviderErrorMapping.map(error, redactor: http.redactor)
        }
        if Task.isCancelled {
            throw ModelProviderError.cancelled
        }
        if try deliver(parser.finish()) {
            return
        }
        for modelEvent in try decoder.bodyEnded() {
            continuation.yield(modelEvent)
        }
    }
}

/// Zieht Ereignisse im Task des Konsumenten aus dem Strom des Arbeits-Tasks.
private actor EventPump {
    typealias Inner = AsyncThrowingStream<ModelEvent, any Error>

    private let redactor: TextRedactor
    private var work: (@Sendable (Inner.Continuation) async throws -> Void)?
    private var iterator: Inner.Iterator?
    private var isDone = false

    init(redactor: TextRedactor, work: @escaping @Sendable (Inner.Continuation) async throws -> Void) {
        self.redactor = redactor
        self.work = work
    }

    func next() async throws -> ModelEvent? {
        if isDone {
            return nil
        }
        if Task.isCancelled {
            finish()
            throw ModelProviderError.cancelled
        }
        var current: Inner.Iterator
        if let iterator {
            current = iterator
        } else if let work {
            self.work = nil
            current = Self.launch(work: work, redactor: redactor)
        } else {
            finish()
            return nil
        }
        do {
            let event = try await current.next(isolation: self)
            iterator = current
            guard let event else {
                // Der Arbeits-Task endet immer mit `.completed` oder einem Fehler;
                // ein Ende ohne beides heisst: Der Konsument wurde abgebrochen.
                finish()
                throw ModelProviderError.cancelled
            }
            if case .completed = event {
                finish()
            }
            return event
        } catch {
            finish()
            throw ProviderErrorMapping.map(error, redactor: redactor)
        }
    }

    /// Gibt den inneren Strom frei; ein noch laufender Arbeits-Task wird dadurch abgebrochen.
    private func finish() {
        isDone = true
        work = nil
        iterator = nil
    }

    /// Startet den Arbeits-Task ausserhalb des Actors (er hält den Actor nicht fest).
    /// Endet der innere Strom (Abbruch, Freigabe), wird der Task abgebrochen.
    private nonisolated static func launch(
        work: @escaping @Sendable (Inner.Continuation) async throws -> Void,
        redactor: TextRedactor
    ) -> Inner.Iterator {
        let (stream, continuation) = Inner.makeStream()
        let task = Task {
            do {
                try await work(continuation)
                continuation.finish()
            } catch {
                continuation.finish(throwing: ProviderErrorMapping.map(error, redactor: redactor))
            }
        }
        continuation.onTermination = { _ in
            task.cancel()
        }
        return stream.makeAsyncIterator()
    }
}
