import Foundation

/// Feste Sortierregeln, damit keine Ausgabe von der Reihenfolge eines Wörterbuchs oder einer
/// Menge abhängt. Letzter Entscheid ist immer die Identität.
enum PlanOrdering {
    /// Totale Ordnung über Identitäten.
    static func idKey(_ id: PlanItemID) -> String {
        switch id {
        case .record(let recordID):
            return "r:" + recordID.description
        case .apple(let key):
            return "a:" + entryKey(key)
        }
    }

    static func entryKey(_ key: AppleItemKey) -> String {
        let occurrence = key.occurrenceDate.map { String($0.timeIntervalSinceReferenceDate) } ?? "-"
        return key.entity.rawValue + ":" + key.localID + ":" + occurrence
    }

    /// Zeitpunkt eines Eintrags: Termin Beginn, Erinnerung Fälligkeit, sonst der zuletzt bekannte.
    static func time(of item: PlanItem) -> Date? {
        if let event = item.event {
            return event.start
        }
        if let reminder = item.reminder {
            return reminder.due?.date
        }
        return item.record?.lastKnown.date
    }

    /// Nach Zeit (ohne Zeit zuletzt), dann Titel, dann Identität.
    static func precedes(_ lhs: PlanItem, _ rhs: PlanItem) -> Bool {
        compare(time(of: lhs), lhs.title, idKey(lhs.id), time(of: rhs), rhs.title, idKey(rhs.id))
    }

    static func entryPrecedes(_ lhs: AppleEntry, _ rhs: AppleEntry) -> Bool {
        compare(lhs.date, lhs.title, entryKey(lhs.key), rhs.date, rhs.title, entryKey(rhs.key))
    }

    static func compare(
        _ lhsTime: Date?, _ lhsTitle: String, _ lhsKey: String,
        _ rhsTime: Date?, _ rhsTitle: String, _ rhsKey: String
    ) -> Bool {
        switch (lhsTime, rhsTime) {
        case let (left?, right?) where left != right:
            return left < right
        case (.some, nil):
            return true
        case (nil, .some):
            return false
        default:
            break
        }
        if lhsTitle != rhsTitle {
            return lhsTitle < rhsTitle
        }
        return lhsKey < rhsKey
    }

    /// Entfernt doppelte Identitäten; die erste bleibt.
    static func unique(_ items: [PlanItem]) -> [PlanItem] {
        var seen = Set<PlanItemID>()
        return items.filter { seen.insert($0.id).inserted }
    }
}
