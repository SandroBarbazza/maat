import Foundation
import MaatCore

/// Erzeugt Anthropic- und OpenAI-kompatible Anbieter (L28).
/// Stub (WP_0001): `make` wirft `ModelProviderError.notConfigured`; Umsetzung WP_0017.
public struct ProviderFactory: ModelProviderFactory {
    private let transport: any HTTPTransport

    public init(transport: any HTTPTransport = URLSessionTransport()) {
        self.transport = transport
    }

    public func make(_ config: ProviderConfig, secret: String?) throws -> any ModelProvider {
        throw ModelProviderError.notConfigured
    }
}
