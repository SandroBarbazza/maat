import Foundation

/// Ein lokaler Kalendertag ohne Zeitzone.
public struct DayKey: Hashable, Sendable, Codable, Comparable {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Der Tag, in dem `date` im Kalender `calendar` liegt.
    public init(_ date: Date, calendar: Calendar) {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        self.year = components.year ?? 1
        self.month = components.month ?? 1
        self.day = components.day ?? 1
    }

    /// Liest die Form "YYYY-MM-DD". Ungültige Zeichenketten oder Tage ergeben `nil`.
    public init?(iso: String) {
        let bytes = Array(iso.utf8)
        guard bytes.count == 10, bytes[4] == UInt8(ascii: "-"), bytes[7] == UInt8(ascii: "-") else {
            return nil
        }
        let digitPositions = [0, 1, 2, 3, 5, 6, 8, 9]
        for position in digitPositions {
            let byte = bytes[position]
            guard byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") else {
                return nil
            }
        }
        func number(_ range: Range<Int>) -> Int {
            range.reduce(0) { $0 * 10 + Int(bytes[$1] - UInt8(ascii: "0")) }
        }
        let year = number(0..<4)
        let month = number(5..<7)
        let day = number(8..<10)
        guard year >= 1, (1...12).contains(month), day >= 1, day <= DayKey.daysInMonth(year: year, month: month) else {
            return nil
        }
        self.init(year: year, month: month, day: day)
    }

    /// Die Form "YYYY-MM-DD".
    public var iso: String {
        DayKey.pad(year, width: 4) + "-" + DayKey.pad(month, width: 2) + "-" + DayKey.pad(day, width: 2)
    }

    /// Beginn des lokalen Tages im Kalender `calendar`.
    public func start(in calendar: Calendar) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 0
        components.minute = 0
        components.second = 0
        guard let date = calendar.date(from: components) else {
            return calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0))
        }
        return calendar.startOfDay(for: date)
    }

    /// Der lokale Kalendertag als Intervall; 23 bzw. 25 Stunden an Tagen der Zeitumstellung.
    public func interval(in calendar: Calendar) -> DateInterval {
        let start = start(in: calendar)
        var end = start.addingTimeInterval(86_400)
        if let next = calendar.date(byAdding: .day, value: 1, to: start) {
            end = calendar.startOfDay(for: next)
        }
        if end <= start {
            end = start.addingTimeInterval(86_400)
        }
        return DateInterval(start: start, end: end)
    }

    public static func < (lhs: DayKey, rhs: DayKey) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    private static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12:
            return 31
        case 4, 6, 9, 11:
            return 30
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
            return isLeap ? 29 : 28
        default:
            return 0
        }
    }

    private static func pad(_ value: Int, width: Int) -> String {
        let text = String(value)
        guard text.count < width else { return text }
        return String(repeating: "0", count: width - text.count) + text
    }
}
