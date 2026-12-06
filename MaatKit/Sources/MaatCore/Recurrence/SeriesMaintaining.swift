import Foundation

public protocol SeriesMaintaining: Sendable {
    /// `true`, wenn Apple- oder maat-Daten geändert wurden.
    func maintain() async throws -> Bool
}
