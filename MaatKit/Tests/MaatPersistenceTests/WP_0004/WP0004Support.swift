import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatPersistence

/// Gemeinsame Hilfen der Tests von v1/WP_0004. Nur synthetische Daten, nur In-Memory-Speicher
/// (`storeURL: nil` bzw. `makeContainer(storeURL: nil)`), nie eine Store-Datei.
enum WP0004Env {
    /// 2026-12-07 07:00 UTC, ganze Sekunden.
    static let base = Date(timeIntervalSince1970: 1_796_626_800)

    static func clock() -> TestClock {
        TestClock(base)
    }

    /// Ein Store über einem eigenen, neuen In-Memory-Container.
    static func freshStore(clock: TestClock) throws -> SwiftDataMaatStore {
        let container = try SwiftDataMaatStore.makeContainer(storeURL: nil)
        return try SwiftDataMaatStore(container: container, clock: clock)
    }

    /// Das ganze Journal. Folgenummern sind nicht negativ; der Startwert ist im WP nicht festgelegt.
    static func fullJournal(_ store: SwiftDataMaatStore) async throws -> [ChangeEntry] {
        try await store.journal(after: -1)
    }

    static func sortedByID<R: MaatRecord>(_ records: [R]) -> [R] {
        records.sorted { $0.id.raw.uuidString < $1.id.raw.uuidString }
    }

    /// Prüft, dass jede Folgenummer genau um eins grösser ist als die vorherige.
    static func expectGapless(_ entries: [ChangeEntry], sourceLocation: SourceLocation = #_sourceLocation) {
        for (previous, next) in zip(entries, entries.dropFirst()) {
            #expect(next.sequence == previous.sequence + 1, sourceLocation: sourceLocation)
        }
    }

    /// Prüft, dass die logische Zeit in der gegebenen Reihenfolge streng steigt.
    static func expectStrictlyIncreasingLogicalTime(
        _ entries: [ChangeEntry],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        for (previous, next) in zip(entries, entries.dropFirst()) {
            #expect(next.logicalTime > previous.logicalTime, sourceLocation: sourceLocation)
        }
    }

    // MARK: Synthetische Datensätze

    static func area(_ name: String, sortIndex: Int = 0, id: MaatID = MaatID()) -> Area {
        Area(
            id: id,
            name: name,
            colorName: "blau",
            targetListID: "liste-synth-1",
            targetCalendarID: nil,
            sortIndex: sortIndex,
            archivedAt: nil
        )
    }

    static func appSetting(_ key: String, value: String, id: MaatID = MaatID()) -> AppSetting {
        AppSetting(id: id, key: key, value: value)
    }

    static func estimate(minutes: Int) -> Estimate {
        Estimate(id: MaatID(), itemID: MaatID(), totalMinutes: minutes)
    }

    static func item() -> ItemRecord {
        ItemRecord(
            id: MaatID(),
            ref: AppleItemKey(
                entity: .reminder,
                localID: "lokal-synth-1",
                externalID: "extern-synth-1",
                calendarID: "kal-synth-1",
                sourceID: "quelle-synth-1",
                occurrenceDate: nil
            ),
            state: .unavailable(since: base),
            lastKnown: ItemFingerprint(
                title: "Synthetische Aufgabe",
                calendarID: "kal-synth-1",
                date: base.addingTimeInterval(86_400),
                isCompleted: false,
                completionDate: nil
            ),
            isWorkBlock: false,
            isDeadline: true,
            parentID: MaatID(),
            seriesID: nil,
            startedAt: base.addingTimeInterval(3_600),
            createdAt: base
        )
    }

    static func sessionEvent(_ kind: SessionEventKind = .start, offset: TimeInterval = 0) -> SessionEvent {
        SessionEvent(
            id: MaatID(),
            sessionID: MaatID(),
            kind: kind,
            taskItemID: MaatID(),
            at: base.addingTimeInterval(offset),
            deviceID: "geraet-synth-1"
        )
    }

    static func proposal() -> Proposal {
        Proposal(
            id: MaatID(),
            origin: .mcp(clientName: "Synth-Client"),
            createdAt: base,
            status: .pending,
            actions: [ProposedAction(id: MaatID(), payload: .complete(true))],
            conversationID: MaatID()
        )
    }

    static func chatMessage() -> ChatMessage {
        ChatMessage(
            id: MaatID(),
            conversationID: MaatID(),
            index: 3,
            role: .assistant,
            parts: [
                .text("Synthetische Antwort"),
                .toolCall(ToolCall(
                    id: "aufruf-synth-1",
                    name: "maat_synth",
                    arguments: .object(["titel": .string("Synthetisch"), "offen": .bool(true)])
                )),
            ],
            origin: ModelSelection(providerID: MaatID(), modelID: "modell-synth"),
            opaque: Data([0x01, 0x02, 0x03])
        )
    }

    static func accessPolicy() -> ModelAccessPolicy {
        ModelAccessPolicy(
            id: ModelAccessPolicy.singletonID,
            allowedCalendarIDs: ["kal-synth-1", "kal-synth-2"],
            allowedActions: [.readEvents, .proposeMove],
            updatedAt: base
        )
    }

    /// Ein Chatbeitrag, dessen Nutzlast sich mit einem `JSONEncoder` (Standardstrategien) nicht kodieren lässt.
    static func unencodableChatMessage() -> ChatMessage {
        ChatMessage(
            id: MaatID(),
            conversationID: MaatID(),
            index: 0,
            role: .tool,
            parts: [.toolResult(callID: "aufruf-synth-2", content: .number(.nan), isError: false, sourceTags: [])],
            origin: nil,
            opaque: nil
        )
    }
}
