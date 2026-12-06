import Foundation

/// Reine, auf Zweck, Zeitraum und Felder beschränkte Leseantwort für Modelle.
/// Stub (WP_0001): wirft `MaatError.notImplemented`; Umsetzung WP_0016.
public enum ReadScope {
    public static func answer(
        _ purpose: ReadPurpose,
        snapshot: PlanningSnapshot,
        policy: ModelAccessPolicy,
        time: TimeReport?,
        handle: (PlanItemID) -> String,
        calendar: Calendar
    ) throws -> ScopedResult {
        throw MaatError.notImplemented("ReadScope.answer")
    }
}
