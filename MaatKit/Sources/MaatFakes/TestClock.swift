import Foundation
import MaatCore

/// Steuerbare Uhr für Tests und den Demo-Modus.
public final class TestClock: MaatClock, @unchecked Sendable {
    /// Gregorianisch, Europe/Zurich, Wochenbeginn Montag, de_CH.
    public static let zurich: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich") ?? TimeZone(secondsFromGMT: 3600) ?? TimeZone.current
        calendar.locale = Locale(identifier: "de_CH")
        calendar.firstWeekday = 2
        return calendar
    }()

    public let calendar: Calendar

    private let lock = NSLock()
    private var current: Date

    public init(_ now: Date, calendar: Calendar = TestClock.zurich) {
        self.current = now
        self.calendar = calendar
    }

    public func now() -> Date {
        lock.withLock { current }
    }

    public func set(_ now: Date) {
        lock.withLock { current = now }
    }

    public func advance(_ seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds) }
    }
}
