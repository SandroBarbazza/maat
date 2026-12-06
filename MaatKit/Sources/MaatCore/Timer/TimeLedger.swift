import Foundation

/// Faltet Sitzungsereignisse zu Segmenten und Zeiten (L16).
/// Stub (WP_0001): leere Ergebnisse bzw. `.idle`; Umsetzung WP_0009.
public enum TimeLedger {
    public static func segments(_ events: [SessionEvent], now: Date) -> [WorkSegment] {
        []
    }

    public static func bookedSeconds(byTask events: [SessionEvent], now: Date) -> [MaatID: Int] {
        [:]
    }

    public static func state(session: WorkSession?, events: [SessionEvent], blockEnd: Date?, now: Date) -> TimerState {
        .idle(asOf: now)
    }
}
