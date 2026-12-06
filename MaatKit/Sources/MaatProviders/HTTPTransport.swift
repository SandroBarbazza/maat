import Foundation
import MaatCore

public struct HTTPTransportResponse: Sendable {
    public var status: Int
    public var headers: [String: String]
    public var body: AsyncThrowingStream<Data, any Error>

    public init(status: Int, headers: [String: String], body: AsyncThrowingStream<Data, any Error>) {
        self.status = status
        self.headers = headers
        self.body = body
    }
}

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPTransportResponse
}

/// Ungetestete Brücke zu `URLSession`.
/// Stub (WP_0001): wirft `MaatError.notImplemented`, ohne Netzzugriff; Umsetzung WP_0017.
public struct URLSessionTransport: HTTPTransport {
    public init() {}

    public func send(_ request: URLRequest) async throws -> HTTPTransportResponse {
        throw MaatError.notImplemented("URLSessionTransport.send")
    }
}
