import Foundation

/// Zeitquelle. Der Kalender rechnet in lokaler Zeitzone mit Wochenbeginn Montag.
public protocol MaatClock: Sendable {
    func now() -> Date
    var calendar: Calendar { get }
}

/// Systemuhr: aktuelle Zeit, gregorianischer Kalender, aktuelle Zeitzone, Wochenbeginn Montag.
public struct SystemClock: MaatClock {
    public init() {}

    public func now() -> Date {
        Date()
    }

    public var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        calendar.locale = Locale.current
        calendar.firstWeekday = 2
        return calendar
    }
}
