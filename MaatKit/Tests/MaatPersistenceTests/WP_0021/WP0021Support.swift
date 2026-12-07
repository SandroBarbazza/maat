import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatPersistence

// Hilfen der Tests von v1/WP_0021 (Zusammenführung der Änderungsjournale).
// Nur synthetische Daten. SwiftData nur über In-Memory-Container (`makeContainer(storeURL: nil)`),
// nie eine Store-Datei. Zeit nur über `TestClock`, IDs fest.

/// Ein Speicher, der sich zusammenführen lässt.
typealias WP0021Store = any MaatStore & ChangeMerging

enum WP0021Env {
    /// 2026-12-07 07:00 UTC, ganze Sekunden.
    static let base = Date(timeIntervalSince1970: 1_796_626_800)

    /// Fremde Geräte-IDs, die kleiner bzw. grösser sind als jede Geräte-ID der Tests:
    /// `"0-"` liegt vor jeder Ziffer und jedem Buchstaben, `"z"` nach jeder Ziffer, jedem
    /// Grossbuchstaben (UUID-Zeichenketten) und `"geraet-…"`.
    static let smallDevice = "0-geraet-klein"
    static let largeDevice = "z-geraet-gross"

    /// Feste IDs; sie unterscheiden sich nur im letzten Byte.
    static func id(_ number: UInt8, group: UInt8 = 0x21) -> MaatID {
        MaatID(UUID(uuid: (
            0x21, group, 0x00, 0x00, 0x00, 0x00, 0x40, 0x00,
            0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, number
        )))
    }

    static func minutes(_ value: Int) -> TimeInterval {
        TimeInterval(value * 60)
    }

    // MARK: Speicher

    static func swiftDataStore(clock: TestClock) throws -> SwiftDataMaatStore {
        let container = try SwiftDataMaatStore.makeContainer(storeURL: nil)
        return try SwiftDataMaatStore(container: container, clock: clock)
    }

    static func fullJournal(_ store: WP0021Store) async throws -> [ChangeEntry] {
        try await store.journal(after: -1)
    }

    static func lastSequence(_ store: WP0021Store) async throws -> Int64 {
        try await fullJournal(store).map(\.sequence).max() ?? -1
    }

    /// Beide Journale werden zuerst gelesen, dann gegenseitig zusammengeführt (gleichzeitiger Austausch).
    static func exchange(_ a: WP0021Store, _ b: WP0021Store) async throws -> (intoA: MergeReport, intoB: MergeReport) {
        let journalA = try await fullJournal(a)
        let journalB = try await fullJournal(b)
        let intoA = try await a.merge(journalB)
        let intoB = try await b.merge(journalA)
        return (intoA, intoB)
    }

    /// Die Wirkung eines lokalen `apply` mit genau einer Änderung: der neue Journaleintrag.
    static func applyOne(_ store: WP0021Store, _ change: RecordChange) async throws -> ChangeEntry? {
        let before = try await lastSequence(store)
        try await store.apply([change])
        return try await store.journal(after: before).last
    }

    static func sessionEvents(_ store: WP0021Store) async throws -> [SessionEvent] {
        try await store.all(SessionEvent.self)
    }

    /// Prüft, dass jede Folgenummer genau um eins grösser ist als die vorherige.
    static func expectGapless(_ entries: [ChangeEntry], sourceLocation: SourceLocation = #_sourceLocation) {
        for (previous, next) in zip(entries, entries.dropFirst()) {
            #expect(next.sequence == previous.sequence + 1, sourceLocation: sourceLocation)
        }
    }

    // MARK: Journaleinträge von Hand (fremdes Gerät)

    static func encode<R: MaatRecord>(_ record: R) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(record)
    }

    static func upsertEntry<R: MaatRecord>(
        _ record: R,
        device: String,
        time: Int64,
        sequence: Int64? = nil,
        changedAt: Date? = nil
    ) -> ChangeEntry {
        ChangeEntry(
            sequence: sequence ?? time,
            kind: R.kind,
            recordID: record.id,
            isDelete: false,
            payload: encode(record),
            changedAt: changedAt ?? base.addingTimeInterval(TimeInterval(1_000 + time)),
            deviceID: device,
            logicalTime: time
        )
    }

    static func deleteEntry(
        _ kind: RecordKind,
        _ id: MaatID,
        device: String,
        time: Int64,
        sequence: Int64? = nil,
        changedAt: Date? = nil
    ) -> ChangeEntry {
        ChangeEntry(
            sequence: sequence ?? time,
            kind: kind,
            recordID: id,
            isDelete: true,
            payload: nil,
            changedAt: changedAt ?? base.addingTimeInterval(TimeInterval(1_000 + time)),
            deviceID: device,
            logicalTime: time
        )
    }

    static func rawEntry(
        _ kind: RecordKind,
        _ id: MaatID,
        payload: Data?,
        device: String,
        time: Int64
    ) -> ChangeEntry {
        ChangeEntry(
            sequence: time,
            kind: kind,
            recordID: id,
            isDelete: false,
            payload: payload,
            changedAt: base.addingTimeInterval(TimeInterval(1_000 + time)),
            deviceID: device,
            logicalTime: time
        )
    }

    // MARK: Synthetische Datensätze

    static func area(_ number: UInt8, name: String, sortIndex: Int = 0) -> Area {
        Area(
            id: id(number, group: 0xA0),
            name: name,
            colorName: "blau",
            targetListID: "liste-synth-1",
            targetCalendarID: nil,
            sortIndex: sortIndex,
            archivedAt: nil
        )
    }

    static func earmark(_ number: UInt8, day: Int = 8) -> Earmark {
        Earmark(id: id(number, group: 0xEA), itemID: id(number, group: 0x17), day: DayKey(year: 2026, month: 12, day: day))
    }

    static func estimate(_ number: UInt8, minutes: Int) -> Estimate {
        Estimate(id: id(number, group: 0xE5), itemID: id(number, group: 0x17), totalMinutes: minutes)
    }

    static func workSession(_ number: UInt8) -> WorkSession {
        WorkSession(id: id(number, group: 0x5E), blockItemID: nil, plannedMinutes: 60, createdAt: base)
    }

    static func event(
        _ number: UInt8,
        session: UInt8,
        _ kind: SessionEventKind,
        at offset: TimeInterval,
        task: UInt8 = 1,
        device: String
    ) -> SessionEvent {
        SessionEvent(
            id: id(number, group: 0xE0),
            sessionID: id(session, group: 0x5E),
            kind: kind,
            taskItemID: kind == .start || kind == .switchTask ? id(task, group: 0x7A) : nil,
            at: base.addingTimeInterval(offset),
            deviceID: device
        )
    }

    static func task(_ number: UInt8) -> MaatID {
        id(number, group: 0x7A)
    }

    static func item(
        _ number: UInt8,
        localID: String,
        title: String,
        externalID: String = "extern-synth-1",
        isWorkBlock: Bool = false
    ) -> ItemRecord {
        ItemRecord(
            id: id(number, group: 0x17),
            ref: AppleItemKey(
                entity: .reminder,
                localID: localID,
                externalID: externalID,
                calendarID: "kal-synth-1",
                sourceID: "quelle-synth-1",
                occurrenceDate: nil
            ),
            state: .linked,
            lastKnown: ItemFingerprint(
                title: title,
                calendarID: "kal-synth-1",
                date: base.addingTimeInterval(86_400),
                isCompleted: false,
                completionDate: nil
            ),
            isWorkBlock: isWorkBlock,
            isDeadline: false,
            parentID: nil,
            seriesID: nil,
            startedAt: nil,
            createdAt: base
        )
    }

    static func narrowPolicy() -> ModelAccessPolicy {
        ModelAccessPolicy(
            id: ModelAccessPolicy.singletonID,
            allowedCalendarIDs: ["kal-synth-1"],
            allowedActions: [.readEvents],
            updatedAt: base
        )
    }

    static func widePolicy(_ variant: Int = 0) -> ModelAccessPolicy {
        ModelAccessPolicy(
            id: ModelAccessPolicy.singletonID,
            allowedCalendarIDs: ["kal-synth-1", "kal-synth-2", "kal-synth-3"],
            allowedActions: Set(ModelAction.allCases),
            updatedAt: base.addingTimeInterval(TimeInterval(3_600 + variant))
        )
    }

    static func proposal(_ number: UInt8) -> Proposal {
        Proposal(
            id: id(number, group: 0x9A),
            origin: .mcp(clientName: "Synth-Client"),
            createdAt: base,
            status: .pending,
            actions: [ProposedAction(id: id(number, group: 0x9B), payload: .complete(true))],
            conversationID: nil
        )
    }

    static func providerConfig(_ number: UInt8) -> ProviderConfig {
        ProviderConfig(
            id: id(number, group: 0x9C),
            kind: .openAICompatible,
            name: "Synth-Anbieter",
            baseURL: URL(fileURLWithPath: "/synth/anbieter"),
            credentialAccount: "synth-konto",
            defaultModelID: "modell-synth"
        )
    }

    static func appSetting(_ number: UInt8, value: String) -> AppSetting {
        AppSetting(id: id(number, group: 0x9D), key: "synth.einstellung", value: value)
    }

    static func conversation(_ number: UInt8) -> Conversation {
        Conversation(
            id: id(number, group: 0x9E),
            title: "Synthetisches Gespräch",
            createdAt: base,
            selection: ModelSelection(providerID: id(number, group: 0x9C), modelID: "modell-synth")
        )
    }

    static func chatMessage(_ number: UInt8) -> ChatMessage {
        ChatMessage(
            id: id(number, group: 0x9F),
            conversationID: id(number, group: 0x9E),
            index: 0,
            role: .user,
            parts: [.text("Synthetische Frage")],
            origin: nil,
            opaque: nil
        )
    }
}

/// Zwei Geräte mit eigener Uhr. Die Uhr von B liegt 7 Sekunden hinter der von A, damit
/// `changedAt` der beiden Geräte unterscheidbar ist.
struct WP0021Pair {
    let a: WP0021Store
    let b: WP0021Store
    let clockA: TestClock
    let clockB: TestClock

    func advance(_ seconds: TimeInterval) {
        clockA.advance(seconds)
        clockB.advance(seconds)
    }
}

/// Speicherart der parametrisierten Szenarien. Beim In-Memory-Speicher werden die Geräte-IDs in
/// beiden Reihenfolgen geprüft; SwiftData vergibt sie selbst (UUID-Zeichenketten).
struct WP0021Setup: Sendable, CustomTestStringConvertible {
    enum Backend: Sendable {
        case inMemory(String, String)
        case swiftData
    }

    let backend: Backend

    var testDescription: String {
        switch backend {
        case .inMemory(let a, let b): "InMemory \(a)/\(b)"
        case .swiftData: "SwiftData"
        }
    }

    static let all: [WP0021Setup] = [
        WP0021Setup(backend: .inMemory("geraet-a", "geraet-b")),
        WP0021Setup(backend: .inMemory("geraet-b", "geraet-a")),
        WP0021Setup(backend: .swiftData),
    ]

    func makeStore(_ index: Int, clock: TestClock) throws -> WP0021Store {
        switch backend {
        case .inMemory(let a, let b):
            return InMemoryMaatStore(deviceID: index == 0 ? a : b, clock: clock)
        case .swiftData:
            return try WP0021Env.swiftDataStore(clock: clock)
        }
    }

    func pair() throws -> WP0021Pair {
        let clockA = TestClock(WP0021Env.base)
        let clockB = TestClock(WP0021Env.base.addingTimeInterval(-7))
        return WP0021Pair(
            a: try makeStore(0, clock: clockA),
            b: try makeStore(1, clock: clockB),
            clockA: clockA,
            clockB: clockB
        )
    }

    func single() throws -> (store: WP0021Store, clock: TestClock) {
        let clock = TestClock(WP0021Env.base)
        return (try makeStore(0, clock: clock), clock)
    }
}

/// Vergleichbarer Stand aller Arten, nach ID sortiert.
struct WP0021Snapshot: Equatable {
    var areas: [Area]
    var earmarks: [Earmark]
    var estimates: [Estimate]
    var items: [ItemRecord]
    var workSessions: [WorkSession]
    var sessionEvents: [SessionEvent]
    var policies: [ModelAccessPolicy]
    var proposals: [Proposal]
    var providers: [ProviderConfig]
    var settings: [AppSetting]
    var conversations: [Conversation]
    var messages: [ChatMessage]

    static func of(_ store: WP0021Store) async throws -> WP0021Snapshot {
        WP0021Snapshot(
            areas: sorted(try await store.all(Area.self)),
            earmarks: sorted(try await store.all(Earmark.self)),
            estimates: sorted(try await store.all(Estimate.self)),
            items: sorted(try await store.all(ItemRecord.self)),
            workSessions: sorted(try await store.all(WorkSession.self)),
            sessionEvents: sorted(try await store.all(SessionEvent.self)),
            policies: sorted(try await store.all(ModelAccessPolicy.self)),
            proposals: sorted(try await store.all(Proposal.self)),
            providers: sorted(try await store.all(ProviderConfig.self)),
            settings: sorted(try await store.all(AppSetting.self)),
            conversations: sorted(try await store.all(Conversation.self)),
            messages: sorted(try await store.all(ChatMessage.self))
        )
    }

    /// Der Stand ohne gerätegebundene Arten (die auf zwei Geräten verschieden sein dürfen).
    var shared: WP0021Snapshot {
        var copy = self
        copy.policies = []
        copy.proposals = []
        copy.providers = []
        copy.settings = []
        copy.conversations = []
        copy.messages = []
        return copy
    }

    private static func sorted<R: MaatRecord>(_ records: [R]) -> [R] {
        records.sorted { $0.id.raw.uuidString < $1.id.raw.uuidString }
    }
}

/// Ein Journaleintrag ohne Folgenummer und Nutzlast, für Vergleiche zwischen Speichern.
struct WP0021JournalLine: Equatable, CustomStringConvertible {
    var kind: RecordKind
    var recordID: MaatID
    var isDelete: Bool
    var deviceID: String
    var logicalTime: Int64
    var changedAt: Date

    init(_ entry: ChangeEntry) {
        kind = entry.kind
        recordID = entry.recordID
        isDelete = entry.isDelete
        deviceID = entry.deviceID
        logicalTime = entry.logicalTime
        changedAt = entry.changedAt
    }

    var description: String {
        "\(kind.rawValue) \(recordID) \(isDelete ? "del" : "up") \(deviceID)@\(logicalTime)"
    }

    static func lines(_ entries: [ChangeEntry]) -> [WP0021JournalLine] {
        entries.map(WP0021JournalLine.init)
    }

    /// Ordnungsunabhängiger Vergleich.
    static func sortedLines(_ entries: [ChangeEntry]) -> [WP0021JournalLine] {
        lines(entries).sorted { lhs, rhs in
            if lhs.logicalTime != rhs.logicalTime { return lhs.logicalTime < rhs.logicalTime }
            if lhs.deviceID != rhs.deviceID { return lhs.deviceID < rhs.deviceID }
            if lhs.kind != rhs.kind { return lhs.kind.rawValue < rhs.kind.rawValue }
            return lhs.recordID.raw.uuidString < rhs.recordID.raw.uuidString
        }
    }
}
