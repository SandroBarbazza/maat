import Foundation
import MaatCore

/// Erzeugt Anthropic- und OpenAI-kompatible Anbieter (L28).
public struct ProviderFactory: ModelProviderFactory {
    private let transport: any HTTPTransport

    /// Ohne Angabe: der echte Netzwerktransport (`defaultHTTPTransport()` in HTTPTransport.swift).
    public init(transport: any HTTPTransport = defaultHTTPTransport()) {
        self.transport = transport
    }

    /// `.anthropic` ohne Geheimnis (nil oder leer) → `ModelProviderError.notConfigured`.
    /// `.openAICompatible` funktioniert mit und ohne Geheimnis.
    public func make(_ config: ProviderConfig, secret: String?) throws -> any ModelProvider {
        switch config.kind {
        case .anthropic:
            guard let secret, !secret.isEmpty else {
                throw ModelProviderError.notConfigured
            }
            return AnthropicProvider(config: config, secret: secret, transport: transport)
        case .openAICompatible:
            return OpenAICompatibleProvider(config: config, secret: secret, transport: transport)
        }
    }
}
