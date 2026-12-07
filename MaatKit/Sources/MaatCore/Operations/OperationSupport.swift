import Foundation

/// Ein aufgelöster Eintrag einer Operation: aktuelle Referenz, gelesener Eintrag und ein vorhandener
/// Datensatz. Die Auflösung speichert nichts.
struct OperationTarget: Sendable {
    var key: AppleItemKey
    var entry: AppleEntry
    var record: ItemRecord?

    var entity: AppleEntity { key.entity }
    var identity: EntryIdentity { EntryIdentity(key) }

    /// Derselbe Eintrag, auch wenn er über verschiedene `PlanItemID` angesprochen wurde.
    func isSameEntry(as other: OperationTarget) -> Bool {
        if let lhs = record?.id, let rhs = other.record?.id, lhs == rhs { return true }
        return identity == other.identity
    }

    /// Derselbe Datensatz nach einem Apple-Schreiben: Referenz und Eintrag aus der Antwort des Ports.
    func written(_ entry: AppleEntry) -> OperationTarget {
        var key = entry.key
        if key.externalID == nil || key.externalID?.isEmpty == true {
            key.externalID = self.key.externalID
        }
        return OperationTarget(key: key, entry: entry, record: record)
    }
}

/// Alle maat-Änderungen einer Operation; sie gehen in genau einem `apply` an den Speicher.
///
/// `ItemRecord`s werden vor dem Ändern frisch gelesen und nur geschrieben, wenn sie neu sind oder
/// sich tatsächlich unterscheiden.
struct OperationChangeSet: Sendable {
    private var stored: [MaatID: ItemRecord] = [:]
    private var current: [MaatID: ItemRecord] = [:]
    private var order: [MaatID] = []
    private var created: Set<MaatID> = []
    private var identities: [EntryIdentity: MaatID] = [:]
    private var others: [RecordChange] = []

    func itemID(for identity: EntryIdentity) -> MaatID? {
        identities[identity]
    }

    func item(_ id: MaatID) -> ItemRecord? {
        current[id]
    }

    mutating func track(existing record: ItemRecord, identity: EntryIdentity?) {
        if let identity, identities[identity] == nil {
            identities[identity] = record.id
        }
        guard current[record.id] == nil else { return }
        stored[record.id] = record
        current[record.id] = record
        order.append(record.id)
    }

    mutating func track(new record: ItemRecord, identity: EntryIdentity) {
        identities[identity] = record.id
        guard current[record.id] == nil else { return }
        current[record.id] = record
        created.insert(record.id)
        order.append(record.id)
    }

    mutating func modify(_ id: MaatID, _ body: (inout ItemRecord) -> Void) {
        guard var record = current[id] else { return }
        body(&record)
        current[id] = record
    }

    mutating func upsert(_ record: any MaatRecord) {
        others.append(.upsert(record))
    }

    mutating func delete(_ kind: RecordKind, _ id: MaatID) {
        others.append(.delete(kind, id))
    }

    var changes: [RecordChange] {
        var result: [RecordChange] = []
        for id in order {
            guard let record = current[id] else { continue }
            if created.contains(id) || Self.differs(record, from: stored[id]) {
                result.append(.upsert(record))
            }
        }
        return result + others
    }

    /// Vergleicht nach einer JSON-Rundreise wie im Speicher, damit ein unveränderter Datensatz nie
    /// erneut geschrieben wird.
    private static func differs(_ updated: ItemRecord, from stored: ItemRecord?) -> Bool {
        guard let stored else { return true }
        guard updated != stored else { return false }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(updated),
              let normalized = try? JSONDecoder().decode(ItemRecord.self, from: data)
        else { return true }
        return normalized != stored
    }
}

/// Zyklusprüfungen auf den gespeicherten Beziehungen plus der neuen Kante (rein).
enum RelationGraph {
    /// Würde `parent` als Elternaufgabe von `child` einen Kreis schliessen (auch `child == parent`)?
    static func parentCycle(child: MaatID, parent: MaatID, parents: [MaatID: MaatID]) -> Bool {
        var current: MaatID? = parent
        var seen = Set<MaatID>()
        while let id = current {
            if id == child { return true }
            guard seen.insert(id).inserted else { return false }
            current = parents[id]
        }
        return false
    }

    /// Würde «`blocked` wartet auf `prerequisite`» einen Kreis schliessen (auch Selbstbezug)?
    static func dependencyCycle(blocked: MaatID, prerequisite: MaatID, dependencies: [Dependency]) -> Bool {
        var prerequisites: [MaatID: [MaatID]] = [:]
        for dependency in dependencies {
            prerequisites[dependency.blockedItemID, default: []].append(dependency.prerequisiteItemID)
        }
        var stack = [prerequisite]
        var seen = Set<MaatID>()
        while let id = stack.popLast() {
            if id == blocked { return true }
            guard seen.insert(id).inserted else { continue }
            stack.append(contentsOf: prerequisites[id] ?? [])
        }
        return false
    }
}

/// Eingabeprüfungen der Operationen (rein).
enum OperationValidation {
    static func requireText(_ text: String, _ what: String) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MaatError.invalidInput("\(what) darf nicht leer sein.")
        }
    }

    static func requireNonNegative(_ value: Int, _ what: String) throws {
        guard value >= 0 else {
            throw MaatError.invalidInput("\(what) darf nicht negativ sein.")
        }
    }

    static func requireInterval(start: Date, end: Date) throws {
        guard end > start else {
            throw MaatError.invalidInput("Das Ende muss nach dem Beginn liegen.")
        }
    }

    static func validate(_ recurrence: TaskRecurrence) throws {
        switch recurrence {
        case .calendar(let rule):
            try validate(rule)
        case .afterCompletion(let interval):
            guard interval.value >= 1 else {
                throw MaatError.invalidInput("Das Intervall muss mindestens 1 sein.")
            }
        }
    }

    static func validate(_ rule: RecurrenceRule) throws {
        guard rule.interval >= 1 else {
            throw MaatError.invalidInput("Das Intervall muss mindestens 1 sein.")
        }
        if let weekdays = rule.weekdays, weekdays.contains(where: { !(1...7).contains($0) }) {
            throw MaatError.invalidInput("Wochentage müssen zwischen 1 und 7 liegen.")
        }
        if let count = rule.occurrenceCount, count < 1 {
            throw MaatError.invalidInput("Die Anzahl muss mindestens 1 sein.")
        }
    }

    /// Native Regel zu einer Wiederholung: nur «nach Kalender» trägt eine.
    static func nativeRule(_ recurrence: TaskRecurrence?) -> RecurrenceRule? {
        if case .calendar(let rule) = recurrence { return rule }
        return nil
    }
}
