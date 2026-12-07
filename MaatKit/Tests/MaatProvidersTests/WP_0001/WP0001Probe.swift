import Foundation
import Testing
import MaatCore

/// Hilfe der Tests von v1/WP_0001: ein Aufruf muss zurückkehren, mit einem Wert oder einem Fehler vom Typ
/// `MaatError` bzw. `ModelProviderError`. Der Wert wird bewusst nicht geprüft.
enum WP0001Probe {
    static func returns<T>(
        _ label: String,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ body: () async throws -> T
    ) async {
        do {
            _ = try await body()
        } catch is MaatError {
        } catch is ModelProviderError {
        } catch {
            Issue.record(
                "\(label): Fehler ausserhalb von MaatError/ModelProviderError: \(type(of: error))",
                sourceLocation: sourceLocation
            )
        }
    }

    /// Liest einen endlichen Strom bis zum Ende oder bis `limit` Elemente; Fehler wie bei `returns`.
    static func drain<Element>(
        _ label: String,
        _ stream: AsyncThrowingStream<Element, any Error>,
        limit: Int = 100,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        var count = 0
        do {
            for try await _ in stream {
                count += 1
                if count >= limit { break }
            }
        } catch is MaatError {
        } catch is ModelProviderError {
        } catch {
            Issue.record(
                "\(label): Strom endet mit Fehler ausserhalb von MaatError/ModelProviderError: \(type(of: error))",
                sourceLocation: sourceLocation
            )
        }
    }
}
