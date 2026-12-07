import Foundation

/// Änderung, die der Abgleich an einem `ItemRecord` vornimmt. Sie wird unmittelbar vor dem
/// Schreiben auf einen frisch gelesenen Datensatz übertragen und berührt nur `ref`, `lastKnown`
/// (nur bei `linked`) und `state`.
enum RecordUpdate: Sendable, Equatable {
    case linked(ref: AppleItemKey, lastKnown: ItemFingerprint)
    case ambiguous
    case unavailable
    case deleted(at: Date)

    /// Der geänderte Datensatz, oder `nil`, wenn er gelöscht ist oder sich nichts ändert.
    /// `since` bleibt beim wiederholten Feststellen desselben Zustands.
    func applied(to record: ItemRecord, now: Date) -> ItemRecord? {
        if case .deleted = record.state { return nil }
        var updated = record
        switch self {
        case .linked(let ref, let lastKnown):
            updated.ref = ref
            updated.lastKnown = lastKnown
            updated.state = .linked
        case .ambiguous:
            if case .ambiguous = record.state {} else { updated.state = .ambiguous(since: now) }
        case .unavailable:
            if case .unavailable = record.state {} else { updated.state = .unavailable(since: now) }
        case .deleted(let at):
            updated.state = .deleted(at: at)
        }
        return Self.differs(updated, from: record) ? updated : nil
    }

    /// Vergleicht nach einer JSON-Rundreise wie im Speicher, damit ein unveränderter Datensatz nie
    /// erneut geschrieben wird.
    private static func differs(_ updated: ItemRecord, from stored: ItemRecord) -> Bool {
        guard updated != stored else { return false }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(updated),
              let normalized = try? JSONDecoder().decode(ItemRecord.self, from: data)
        else { return true }
        return normalized != stored
    }
}

/// Eine Änderung zusammen mit der Referenz, auf der ihre Auflösung beruht. Trägt der frisch
/// gelesene Datensatz inzwischen eine andere Referenz (ein anderer Schreiber hat sie nachgeführt),
/// passt die Änderung nicht mehr und entfällt; das folgende Laden gleicht mit der neuen Referenz ab.
struct PendingRecordUpdate: Sendable, Equatable {
    var base: AppleItemKey
    var update: RecordUpdate

    /// Beruht die Änderung noch auf der Referenz des frisch gelesenen Datensatzes?
    func fits(_ fresh: ItemRecord) -> Bool {
        fresh.ref == base
    }
}
