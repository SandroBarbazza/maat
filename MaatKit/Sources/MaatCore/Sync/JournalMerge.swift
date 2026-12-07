import Foundation

/// Reine Regeln für die Zusammenführung fremder Journaleinträge (L33, C15).
///
/// `decide` liest keine Nutzlasten und greift auf keinen Port und keine Uhr zu. Die Speicher wenden
/// `Decision.apply` in der gelieferten Reihenfolge an und nutzen `storedPayload(for:localPayload:)`
/// für die Nutzlast des Datensatzes; damit bleiben beide Speicher dünne, gleiche Anwender.
///
/// Regeln, in dieser Reihenfolge je fremdem Eintrag:
/// 1. Bekannt (gleiche `deviceID`, `logicalTime`, `kind`, `recordID` lokal oder bereits in dieser
///    Zusammenführung übernommen) → übersprungen.
/// 2. Gerätegebundene Art (`deviceLocalKinds`, allein nach `kind`) → übersprungen, nie übernommen.
/// 3. `sessionEvent`, `workSession`: nur anfügen. Ein Upsert wird übernommen, wenn das Journal für
///    diese ID noch keinen Upsert kennt; sonst und bei Löschungen → übersprungen. Nie ein Konflikt.
/// 4. Übrige Arten: Verglichen wird mit dem jüngsten bisher bekannten Eintrag des Datensatzes (lokal
///    oder in dieser Zusammenführung übernommen), geordnet nach `logicalTime`, dann `deviceID`
///    (`String`, `>`). Der jüngere gewinnt; ein unterlegener fremder Eintrag wird übersprungen.
///    Stammt der verglichene Eintrag von einem anderen Gerät, zählt der Fall als Konflikt (gewonnen
///    oder verloren); ein Eintrag desselben Geräts ist eine Nachfolge. Ohne bekannten Eintrag wird
///    der fremde übernommen, auch eine Löschung.
/// Fremde Einträge werden aufsteigend nach (`logicalTime`, `deviceID`, Art, ID, Löschung, dann
/// `changedAt` und Nutzlast) verarbeitet; `apply` hat diese Reihenfolge. `logicalTime` ist das Maximum aus lokaler Zeit und
/// allen fremden Zeiten, auch übersprungener Einträge.
public enum JournalMerge {
    public struct Decision: Sendable, Equatable {
        /// Fremde Einträge, die lokal wirksam werden, unverändert.
        public var apply: [ChangeEntry]
        /// Bereits bekannt, gerätegebunden oder unterlegen.
        public var skipped: Int
        /// Konkurrierende Änderungen am selben Datensatz.
        public var conflicts: Int
        /// Neue lokale logische Zeit.
        public var logicalTime: Int64

        public init(apply: [ChangeEntry], skipped: Int, conflicts: Int, logicalTime: Int64) {
            self.apply = apply
            self.skipped = skipped
            self.conflicts = conflicts
            self.logicalTime = logicalTime
        }
    }

    /// Gerätegebundene Arten: werden von einem anderen Gerät nie übernommen. Nicht konfigurierbar.
    public static let deviceLocalKinds: Set<RecordKind> = [
        .accessPolicy, .proposal, .providerConfig, .appSetting, .conversation, .chatMessage,
    ]

    /// Nur anfügbare Arten: Sitzungsdaten.
    static let appendOnlyKinds: Set<RecordKind> = [.sessionEvent, .workSession]

    private struct RecordKey: Hashable {
        let kind: RecordKind
        let id: MaatID
    }

    private struct EntryIdentity: Hashable {
        let deviceID: String
        let logicalTime: Int64
        let kind: RecordKind
        let id: MaatID

        init(_ entry: ChangeEntry) {
            deviceID = entry.deviceID
            logicalTime = entry.logicalTime
            kind = entry.kind
            id = entry.recordID
        }
    }

    public static func decide(local: [ChangeEntry], remote: [ChangeEntry], localLogicalTime: Int64) -> Decision {
        var known = Set<EntryIdentity>()
        var youngest: [RecordKey: ChangeEntry] = [:]
        var sessionUpserts = Set<RecordKey>()

        for entry in local {
            known.insert(EntryIdentity(entry))
            let key = RecordKey(kind: entry.kind, id: entry.recordID)
            if let current = youngest[key] {
                if isYounger(entry, than: current) {
                    youngest[key] = entry
                }
            } else {
                youngest[key] = entry
            }
            if appendOnlyKinds.contains(entry.kind), !entry.isDelete {
                sessionUpserts.insert(key)
            }
        }

        var apply: [ChangeEntry] = []
        var skipped = 0
        var conflicts = 0
        var logicalTime = localLogicalTime

        for entry in remote.sorted(by: processingPrecedes) {
            logicalTime = max(logicalTime, entry.logicalTime)
            let identity = EntryIdentity(entry)
            let key = RecordKey(kind: entry.kind, id: entry.recordID)

            if known.contains(identity) {
                skipped += 1
                continue
            }
            if deviceLocalKinds.contains(entry.kind) {
                skipped += 1
                continue
            }
            if appendOnlyKinds.contains(entry.kind) {
                if entry.isDelete || sessionUpserts.contains(key) {
                    skipped += 1
                } else {
                    sessionUpserts.insert(key)
                    known.insert(identity)
                    apply.append(entry)
                }
                continue
            }

            if let current = youngest[key] {
                if current.deviceID != entry.deviceID {
                    conflicts += 1
                }
                guard isYounger(entry, than: current) else {
                    skipped += 1
                    continue
                }
            }
            youngest[key] = entry
            known.insert(identity)
            apply.append(entry)
        }

        return Decision(apply: apply, skipped: skipped, conflicts: conflicts, logicalTime: logicalTime)
    }

    /// Nutzlast, die ein Speicher für einen übernommenen Upsert ablegt, kodiert wie jede andere
    /// (`JSONEncoder`, Standardstrategien, `.sortedKeys`). `nil`, wenn der Eintrag keine Nutzlast hat,
    /// sie sich nicht als Datensatz seiner Art lesen lässt, ihre ID von `recordID` abweicht oder die
    /// Art gerätegebunden ist: Der Eintrag wird dann übersprungen.
    ///
    /// `ItemRecord`: `ref.localID` und `lastKnown` sind gerätegebunden und bleiben aus `localPayload`
    /// (dem lokal vorhandenen Datensatz) stehen; ohne lesbaren lokalen Datensatz gilt der fremde ganz.
    package static func storedPayload(for entry: ChangeEntry, localPayload: Data?) -> Data? {
        guard !entry.isDelete,
              !deviceLocalKinds.contains(entry.kind),
              let payload = entry.payload else { return nil }
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        func reencode<R: MaatRecord>(_ type: R.Type) -> Data? {
            guard let record = try? decoder.decode(R.self, from: payload),
                  record.id == entry.recordID else { return nil }
            return try? encoder.encode(record)
        }

        func mergeItem() -> Data? {
            guard var item = try? decoder.decode(ItemRecord.self, from: payload),
                  item.id == entry.recordID else { return nil }
            if let localPayload, let local = try? decoder.decode(ItemRecord.self, from: localPayload) {
                item.ref.localID = local.ref.localID
                item.lastKnown = local.lastKnown
            }
            return try? encoder.encode(item)
        }

        switch entry.kind {
        case .area: return reencode(Area.self)
        case .areaSource: return reencode(AreaSource.self)
        case .item: return mergeItem()
        case .areaAssignment: return reencode(AreaAssignment.self)
        case .blockTask: return reencode(BlockTask.self)
        case .deadlineLink: return reencode(DeadlineLink.self)
        case .dependency: return reencode(Dependency.self)
        case .earmark: return reencode(Earmark.self)
        case .estimate: return reencode(Estimate.self)
        case .series: return reencode(RecurringSeries.self)
        case .calendarSetting: return reencode(CalendarSetting.self)
        case .workSession: return reencode(WorkSession.self)
        case .sessionEvent: return reencode(SessionEvent.self)
        case .accessPolicy, .proposal, .conversation, .chatMessage, .providerConfig, .appSetting:
            return nil
        }
    }

    /// `true`, wenn `entry` nach (`logicalTime`, `deviceID`) jünger ist als `other`.
    private static func isYounger(_ entry: ChangeEntry, than other: ChangeEntry) -> Bool {
        if entry.logicalTime != other.logicalTime {
            return entry.logicalTime > other.logicalTime
        }
        return entry.deviceID > other.deviceID
    }

    private static func processingPrecedes(_ lhs: ChangeEntry, _ rhs: ChangeEntry) -> Bool {
        if lhs.logicalTime != rhs.logicalTime { return lhs.logicalTime < rhs.logicalTime }
        if lhs.deviceID != rhs.deviceID { return lhs.deviceID < rhs.deviceID }
        if lhs.kind != rhs.kind { return lhs.kind.rawValue < rhs.kind.rawValue }
        if lhs.recordID != rhs.recordID { return lhs.recordID.raw.uuidString < rhs.recordID.raw.uuidString }
        if lhs.isDelete != rhs.isDelete { return !lhs.isDelete }
        if lhs.changedAt != rhs.changedAt { return lhs.changedAt < rhs.changedAt }
        let lhsPayload = lhs.payload ?? Data()
        let rhsPayload = rhs.payload ?? Data()
        return lhsPayload.lexicographicallyPrecedes(rhsPayload)
    }
}
