import Foundation
import MaatCore
import Network
import Synchronization

public struct HTTPExchangeRequest: Sendable, Equatable {
    public var method: String
    public var path: String
    public var headers: [String: String]
    public var body: Data

    public init(method: String, path: String, headers: [String: String], body: Data) {
        self.method = method
        self.path = path
        self.headers = headers
        self.body = body
    }
}

public struct HTTPExchangeResponse: Sendable, Equatable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String], body: Data) {
        self.status = status
        self.headers = headers
        self.body = body
    }
}

public protocol HTTPListening: Sendable {
    func start(port: Int, handler: @escaping @Sendable (HTTPExchangeRequest) async -> HTTPExchangeResponse) async throws
    func stop() async
}

/// HTTP/1.1-Listener mit Network.framework, gebunden ausschliesslich an 127.0.0.1 (L30, WP_0019).
///
/// Eine Anfrage je Verbindung, Antwort mit `Connection: close`. Die Zerlegung liegt im getesteten
/// `HTTPWire`; Kopfbereich über 16 KiB oder Körper über 1 MiB schliessen die Verbindung. Jede
/// Verbindung hat eine feste Höchstdauer. Keine Protokollierung. Nicht automatisiert getestet.
public final class LoopbackHTTPListener: HTTPListening, HTTPListenerFailureReporting {
    private let core = LoopbackListenerCore()

    public init() {}

    public func start(port: Int, handler: @escaping @Sendable (HTTPExchangeRequest) async -> HTTPExchangeResponse) async throws {
        try await core.start(port: port, handler: handler, onFailure: {})
    }

    func start(
        port: Int,
        handler: @escaping @Sendable (HTTPExchangeRequest) async -> HTTPExchangeResponse,
        onFailure: @escaping @Sendable () async -> Void
    ) async throws {
        try await core.start(port: port, handler: handler, onFailure: onFailure)
    }

    public func stop() async {
        await core.stop()
    }
}

/// Ergänzung zu `HTTPListening` (C14) innerhalb von `MaatMCP`: meldet einen Ausfall des Listeners
/// nach erfolgreichem Start. Das öffentliche Protokoll kennt keinen solchen Rückkanal.
protocol HTTPListenerFailureReporting: Sendable {
    func start(
        port: Int,
        handler: @escaping @Sendable (HTTPExchangeRequest) async -> HTTPExchangeResponse,
        onFailure: @escaping @Sendable () async -> Void
    ) async throws
}

/// Zustand des Listeners; nur über den Actor veränderbar.
actor LoopbackListenerCore {
    /// Zeit bis zum vollständigen Empfang der Anfrage.
    static let receiveTimeout: DispatchTimeInterval = .seconds(10)
    /// Höchstdauer einer Verbindung samt Verarbeitung und Antwort.
    static let connectionTimeout: DispatchTimeInterval = .seconds(120)
    /// Höchstdauer bis zur Bereitschaft des Listeners.
    static let startTimeout: DispatchTimeInterval = .seconds(5)
    /// Höchstzahl gleichzeitig offener Verbindungen; weitere werden sofort geschlossen.
    static let maxConnections = 16

    private let queue = DispatchQueue(label: "maat.mcp.loopback-listener")
    private var listener: NWListener?
    private var phase: ListenerPhase?

    func start(
        port: Int,
        handler: @escaping @Sendable (HTTPExchangeRequest) async -> HTTPExchangeResponse,
        onFailure: @escaping @Sendable () async -> Void
    ) async throws {
        stopCurrent()
        guard (1...65535).contains(port), let localPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            throw MaatError.invalidInput("Ungültiger Port")
        }

        let parameters = NWParameters.tcp
        // Nur IPv4-Loopback: lokaler Endpunkt 127.0.0.1, keine Wildcard-Adresse.
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(IPv4Address.loopback), port: localPort)
        parameters.acceptLocalOnly = true
        parameters.includePeerToPeer = false
        if let ipOptions = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ipOptions.version = .v4
        }

        let newListener: NWListener
        do {
            newListener = try NWListener(using: parameters)
        } catch {
            throw MaatError.unavailable("Der Listener konnte nicht angelegt werden.")
        }

        let queue = self.queue
        let connections = ConnectionLimiter(limit: Self.maxConnections)
        newListener.newConnectionHandler = { connection in
            LoopbackConnection.serve(connection, queue: queue, limiter: connections, handler: handler)
        }

        let newPhase = ListenerPhase()
        listener = newListener
        phase = newPhase
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                // Ein Zustandshandler für die ganze Lebensdauer: vor `.ready` beendet ein Fehler
                // den Start, danach wird er als Ausfall gemeldet. Kein Fenster dazwischen.
                newListener.stateUpdateHandler = { [weak self] state in
                    switch state {
                    case .ready:
                        if newPhase.markReady() {
                            continuation.resume()
                        }
                    case .failed, .waiting:
                        newListener.cancel()
                        switch newPhase.finish() {
                        case .starting:
                            continuation.resume(throwing: MaatError.unavailable("Der Port ist nicht verfügbar."))
                        case .ready:
                            guard !newPhase.isSilenced else {
                                break
                            }
                            Task {
                                await self?.discard(newPhase)
                                await onFailure()
                            }
                        case .finished:
                            break
                        }
                    case .cancelled:
                        if newPhase.finish() == .starting {
                            continuation.resume(throwing: MaatError.unavailable("Der Listener wurde geschlossen."))
                        }
                    default:
                        break
                    }
                }
                queue.asyncAfter(deadline: .now() + Self.startTimeout) {
                    if newPhase.finishIfStarting() {
                        newListener.cancel()
                        continuation.resume(throwing: MaatError.unavailable("Der Listener wurde nicht bereit."))
                    }
                }
                newListener.start(queue: queue)
            }
        } catch {
            discard(newPhase)
            throw error
        }
    }

    func stop() {
        stopCurrent()
    }

    private func stopCurrent() {
        // Eigenes Schliessen wird nicht als Ausfall gemeldet; ein laufender Start endet über
        // `.cancelled` mit einem Fehler.
        phase?.silence()
        phase = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
    }

    /// Vergisst den Listener der Phase, sofern er noch der aktuelle ist.
    private func discard(_ failed: ListenerPhase) {
        guard phase === failed else {
            return
        }
        failed.silence()
        phase = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
    }
}

/// Lebensphase eines Listeners, threadsicher über `Mutex`.
final class ListenerPhase: Sendable {
    enum State: Sendable, Equatable {
        case starting, ready, finished
    }

    private struct Inner {
        var state: State = .starting
        var silenced = false
    }

    private let inner = Mutex(Inner())

    /// `starting` → `ready`; `true`, wenn der Übergang stattfand.
    func markReady() -> Bool {
        inner.withLock { value in
            guard value.state == .starting else {
                return false
            }
            value.state = .ready
            return true
        }
    }

    /// Setzt `finished` und liefert den vorherigen Zustand.
    func finish() -> State {
        inner.withLock { value in
            let previous = value.state
            value.state = .finished
            return previous
        }
    }

    /// `starting` → `finished`; `true`, wenn der Übergang stattfand.
    func finishIfStarting() -> Bool {
        inner.withLock { value in
            guard value.state == .starting else {
                return false
            }
            value.state = .finished
            return true
        }
    }

    /// Eigenes Schliessen: ein späterer Zustandswechsel wird nicht als Ausfall gemeldet.
    func silence() {
        inner.withLock { $0.silenced = true }
    }

    var isSilenced: Bool {
        inner.withLock { $0.silenced }
    }
}

/// Zählt offene Verbindungen eines Listeners.
final class ConnectionLimiter: Sendable {
    private let limit: Int
    private let open = Mutex(0)

    init(limit: Int) {
        self.limit = limit
    }

    func tryAcquire() -> Bool {
        open.withLock { count in
            guard count < limit else {
                return false
            }
            count += 1
            return true
        }
    }

    func release() {
        open.withLock { count in
            count = max(0, count - 1)
        }
    }
}

/// Eine Verbindung: Empfang bis zur vollständigen Anfrage, eine Antwort, dann schliessen.
enum LoopbackConnection {
    static let chunkSize = 64 * 1024

    static func serve(
        _ connection: NWConnection,
        queue: DispatchQueue,
        limiter: ConnectionLimiter,
        handler: @escaping @Sendable (HTTPExchangeRequest) async -> HTTPExchangeResponse
    ) {
        // Fremde Gegenstellen und Verbindungen über der Obergrenze: schliessen, bevor gelesen wird.
        guard isLoopback(connection.endpoint), limiter.tryAcquire() else {
            connection.cancel()
            return
        }
        let released = OnceFlag()
        let received = OnceFlag()
        connection.stateUpdateHandler = { state in
            switch state {
            case .failed, .waiting:
                connection.cancel()
            case .cancelled:
                if released.claim() {
                    limiter.release()
                }
            default:
                break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + LoopbackListenerCore.receiveTimeout) {
            if received.claim() {
                connection.cancel()
            }
        }
        queue.asyncAfter(deadline: .now() + LoopbackListenerCore.connectionTimeout) {
            connection.cancel()
            // Falls `.cancelled` ausbleibt, wird der Platz spätestens hier frei.
            if released.claim() {
                limiter.release()
            }
        }
        receive(connection, buffer: ReceiveBuffer(), received: received, handler: handler)
    }

    private static func receive(
        _ connection: NWConnection,
        buffer: ReceiveBuffer,
        received: OnceFlag,
        handler: @escaping @Sendable (HTTPExchangeRequest) async -> HTTPExchangeResponse
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: chunkSize) { content, _, isComplete, error in
            guard error == nil else {
                connection.cancel()
                return
            }
            switch buffer.append(content) {
            case .invalid:
                connection.cancel()
            case .incomplete:
                if isComplete {
                    connection.cancel()
                } else {
                    receive(connection, buffer: buffer, received: received, handler: handler)
                }
            case .request(let request):
                // Ist der Empfang schon abgelaufen, wurde die Verbindung bereits geschlossen.
                guard received.claim() else {
                    return
                }
                Task {
                    let response = await handler(request)
                    connection.send(
                        content: HTTPWire.serialize(response),
                        isComplete: true,
                        completion: .contentProcessed { _ in
                            connection.cancel()
                        }
                    )
                }
            }
        }
    }

    private static func isLoopback(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else {
            return false
        }
        switch host {
        case .ipv4(let address):
            return address.isLoopback
        case .ipv6(let address):
            return address.isLoopback
        default:
            return false
        }
    }
}

/// Empfangspuffer einer Verbindung; wächst an Ort und Stelle, ohne Kopie je Teilstück.
final class ReceiveBuffer: Sendable {
    private let data = Mutex(Data())

    /// Hängt `chunk` an und zerlegt den Stand. Über den Grenzen von Kopfbereich oder Körper: `invalid`.
    func append(_ chunk: Data?) -> HTTPWire.ParseResult {
        data.withLock { buffer in
            if let chunk {
                buffer.append(chunk)
            }
            guard buffer.count <= HTTPWire.maxHeaderBytes + 4 + HTTPWire.maxBodyBytes,
                  !HTTPWire.announcesOversizedBody(buffer)
            else {
                return .invalid
            }
            return HTTPWire.parse(buffer)
        }
    }
}

/// Einmal einlösbare Marke, threadsicher über `Mutex`.
final class OnceFlag: Sendable {
    private let claimed = Mutex(false)

    /// `true` genau beim ersten Aufruf.
    func claim() -> Bool {
        claimed.withLock { value in
            if value {
                return false
            }
            value = true
            return true
        }
    }
}
