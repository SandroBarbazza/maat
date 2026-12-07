import Foundation

/// Reine Rechnung zu Schätzung und Rest (L16).
public enum EstimateMath {
    /// Gebuchte Minuten abgerundet plus Rest.
    public static func total(bookedSeconds: Int, remainingMinutes: Int) -> Int {
        bookedMinutes(bookedSeconds) + remainingMinutes
    }

    /// Nie negativ.
    public static func remaining(totalMinutes: Int, bookedSeconds: Int) -> Int {
        max(0, totalMinutes - bookedMinutes(bookedSeconds))
    }

    private static func bookedMinutes(_ seconds: Int) -> Int {
        max(0, seconds) / 60
    }
}
