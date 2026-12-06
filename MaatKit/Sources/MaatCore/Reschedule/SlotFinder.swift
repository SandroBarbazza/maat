import Foundation

/// Reine Suche nach Ersatzterminen (L17).
/// Stub (WP_0001): liefert `[]`; Umsetzung WP_0006.
public enum SlotFinder {
    public static func slots(
        duration: TimeInterval,
        near reference: Date,
        earliest: Date,
        busy: [BusyInterval],
        settings: PlanningSettings,
        calendar: Calendar,
        limit: Int
    ) -> [SlotCandidate] {
        []
    }
}
