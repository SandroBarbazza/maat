import Foundation
import MaatCore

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

/// HTTP/1.1-Listener auf 127.0.0.1 (L30).
/// Stub (WP_0001): `start` wirft `MaatError.notImplemented`, `stop` tut nichts; Umsetzung WP_0019.
public final class LoopbackHTTPListener: HTTPListening {
    public init() {}

    public func start(port: Int, handler: @escaping @Sendable (HTTPExchangeRequest) async -> HTTPExchangeResponse) async throws {
        throw MaatError.notImplemented("LoopbackHTTPListener.start")
    }

    public func stop() async {}
}
