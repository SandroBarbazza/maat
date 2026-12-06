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

/// Standardtransport von `ProviderFactory`. Steht hier, damit `URLSession` nur in dieser
/// Datei vorkommt.
@usableFromInline
func defaultHTTPTransport() -> any HTTPTransport {
    URLSessionTransport()
}

/// Ungetestete Brücke zu `URLSession` — die einzige Stelle mit Netzwerkzugriff.
///
/// - Eigene, flüchtige Sitzung: kein Zwischenspeicher, keine Cookies, keine
///   gespeicherten Zugangsdaten.
/// - Weiterleitungen werden nicht befolgt: Die 3xx-Antwort kommt unverändert zurück.
///   So gelangt kein Header mit Geheimnis (`x-api-key`, `Authorization`) an einen
///   anderen Host.
/// - Der Körper kommt stückweise: Ein Stück endet an einem Zeilenende (`\n`) oder
///   nach `chunkLimit` Bytes, damit Server-Sent-Events ohne Verzögerung ankommen.
/// - Bricht der aufrufende Task während `send` ab, bricht `bytes(for:)` die Anfrage
///   ab. Endet der Körperstrom (der Leser hört auf, bricht ab oder gibt ihn frei),
///   werden der Lese-Task und die Datenaufgabe abgebrochen.
/// - Fehler (`URLError` usw.) gehen unverändert weiter; die Adapter bilden sie ab.
public struct URLSessionTransport: HTTPTransport {
    private static let chunkLimit = 16 * 1024

    private let session: URLSession
    private let redirectPolicy: RefuseRedirectsDelegate

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        let redirectPolicy = RefuseRedirectsDelegate()
        self.redirectPolicy = redirectPolicy
        self.session = URLSession(configuration: configuration, delegate: redirectPolicy, delegateQueue: nil)
    }

    public func send(_ request: URLRequest) async throws -> HTTPTransportResponse {
        let (bytes, response) = try await session.bytes(for: request, delegate: redirectPolicy)
        let dataTask = bytes.task
        guard let httpResponse = response as? HTTPURLResponse else {
            dataTask.cancel()
            throw URLError(.badServerResponse)
        }

        var headers: [String: String] = [:]
        for (key, value) in httpResponse.allHeaderFields {
            if let key = key as? String, let value = value as? String {
                headers[key] = value
            }
        }

        let (body, continuation) = AsyncThrowingStream<Data, any Error>.makeStream()
        let reader = Task {
            var chunk = Data()
            do {
                for try await byte in bytes {
                    chunk.append(byte)
                    if byte == 0x0A || chunk.count >= Self.chunkLimit {
                        continuation.yield(chunk)
                        chunk = Data()
                    }
                }
                if !chunk.isEmpty {
                    continuation.yield(chunk)
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in
            reader.cancel()
            dataTask.cancel()
        }

        return HTTPTransportResponse(status: httpResponse.statusCode, headers: headers, body: body)
    }
}

/// Lehnt jede Weiterleitung ab (`nil` an den Abschluss): `URLSession` liefert dann die
/// 3xx-Antwort selbst als Ergebnis. Ohne Zustand, daher `Sendable`.
final class RefuseRedirectsDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
