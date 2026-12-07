import Foundation
import Testing
import MaatCore
import MaatProviders

/// Test-Double für `HTTPTransport`: antwortet ohne Netz mit festem Status und leerem Körper.
private struct WP0001TransportDouble: HTTPTransport {
    var status: Int

    func send(_ request: URLRequest) async throws -> HTTPTransportResponse {
        HTTPTransportResponse(status: status, headers: [:], body: AsyncThrowingStream { $0.finish() })
    }
}

/// Punkt 13 «Kein Abbruch» für `ProviderFactory` mit Test-Double; `URLSessionTransport` wird nie erzeugt.
@Suite("WP_0001 Kein Abbruch: ProviderFactory", .timeLimit(.minutes(1)))
struct WP0001ProviderFactoryNoTrapTests {
    @Test("make kehrt für jede Anbieterart mit und ohne Geheimnis zurück", arguments: [401, 500])
    func make(_ status: Int) async throws {
        let factory = ProviderFactory(transport: WP0001TransportDouble(status: status))
        let urls = [
            try #require(URL(string: "https://example.invalid")),
            try #require(URL(string: "http://wp0001.local:11434/v1")),
        ]
        for kind in ProviderKind.allCases {
            for baseURL in urls {
                for secret in [nil, "wp0001-dummy"] as [String?] {
                    let config = ProviderConfig(id: MaatID(), kind: kind, name: "WP0001 Anbieter", baseURL: baseURL,
                                                credentialAccount: secret == nil ? nil : "wp0001.account",
                                                defaultModelID: "wp0001-model")
                    await WP0001Probe.returns("make \(kind)") { try factory.make(config, secret: secret) }
                }
            }
        }
    }
}
