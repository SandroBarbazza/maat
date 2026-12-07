import Foundation
import Testing
import MaatCore
import MaatFakes

// Hilfen der Tests von v1/WP_0021 (reine Regeln `JournalMerge`, In-Memory-Speicher).
// Nur synthetische Daten, feste IDs, Zeit nur über `TestClock`.

enum WP0021Core {
    /// 2026-12-07 07:00 UTC, ganze Sekunden.
    static let base = Date(timeIntervalSince1970: 1_796_626_800)
    static let deviceA = "geraet-a"
    static let deviceB = "geraet-b"

    static func id(_ number: UInt8, group: UInt8 = 0x21) -> MaatID {
        MaatID(UUID(uuid: (
            0x21, group, 0x00, 0x00, 0x00, 0x00, 0x40, 0x00,
            0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, number
        )))
    }

    static func encode<R: MaatRecord>(_ record: R) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(record)
    }

    static func upsert<R: MaatRecord>(_ record: R, device: String, time: Int64, sequence: Int64? = nil) -> ChangeEntry {
        ChangeEntry(
            sequence: sequence ?? time,
            kind: R.kind,
            recordID: record.id,
            isDelete: false,
            payload: encode(record),
            changedAt: base.addingTimeInterval(TimeInterval(time)),
            deviceID: device,
            logicalTime: time
        )
    }

    static func delete(_ kind: RecordKind, _ id: MaatID, device: String, time: Int64, sequence: Int64? = nil) -> ChangeEntry {
        ChangeEntry(
            sequence: sequence ?? time,
            kind: kind,
            recordID: id,
            isDelete: true,
            payload: nil,
            changedAt: base.addingTimeInterval(TimeInterval(time)),
            deviceID: device,
            logicalTime: time
        )
    }

    /// Ordnungsunabhängiger Vergleich von Eintragslisten.
    static func sorted(_ entries: [ChangeEntry]) -> [ChangeEntry] {
        entries.sorted { lhs, rhs in
            if lhs.logicalTime != rhs.logicalTime { return lhs.logicalTime < rhs.logicalTime }
            if lhs.deviceID != rhs.deviceID { return lhs.deviceID < rhs.deviceID }
            if lhs.kind != rhs.kind { return lhs.kind.rawValue < rhs.kind.rawValue }
            return lhs.recordID.raw.uuidString < rhs.recordID.raw.uuidString
        }
    }

    // MARK: Synthetische Datensätze

    static func area(_ number: UInt8, name: String) -> Area {
        Area(id: id(number, group: 0xA0), name: name, colorName: nil, targetListID: nil, targetCalendarID: nil, sortIndex: 0, archivedAt: nil)
    }

    static func earmark(_ number: UInt8) -> Earmark {
        Earmark(id: id(number, group: 0xEA), itemID: id(number, group: 0x17), day: DayKey(year: 2026, month: 12, day: 8))
    }

    static func workSession(_ number: UInt8) -> WorkSession {
        WorkSession(id: id(number, group: 0x5E), blockItemID: nil, plannedMinutes: nil, createdAt: base)
    }

    static func event(_ number: UInt8, _ kind: SessionEventKind, minute: Int, device: String) -> SessionEvent {
        SessionEvent(
            id: id(number, group: 0xE0),
            sessionID: id(1, group: 0x5E),
            kind: kind,
            taskItemID: kind == .start ? id(1, group: 0x7A) : nil,
            at: base.addingTimeInterval(TimeInterval(minute * 60)),
            deviceID: device
        )
    }

    static func policy(wide: Bool) -> ModelAccessPolicy {
        ModelAccessPolicy(
            id: ModelAccessPolicy.singletonID,
            allowedCalendarIDs: wide ? ["kal-synth-1", "kal-synth-2"] : ["kal-synth-1"],
            allowedActions: wide ? Set(ModelAction.allCases) : [.readEvents],
            updatedAt: base
        )
    }

    /// Je gerätegebundener Art ein fremder Upsert.
    static func deviceLocalUpserts(device: String, from time: Int64) -> [ChangeEntry] {
        [
            upsert(policy(wide: true), device: device, time: time),
            upsert(Proposal(
                id: id(1, group: 0x9A),
                origin: .mcp(clientName: "Synth-Client"),
                createdAt: base,
                status: .pending,
                actions: [ProposedAction(id: id(1, group: 0x9B), payload: .complete(true))],
                conversationID: nil
            ), device: device, time: time + 1),
            upsert(ProviderConfig(
                id: id(1, group: 0x9C),
                kind: .anthropic,
                name: "Synth-Anbieter",
                baseURL: URL(fileURLWithPath: "/synth/anbieter")
            ), device: device, time: time + 2),
            upsert(AppSetting(id: id(1, group: 0x9D), key: "synth.einstellung", value: "fremd"), device: device, time: time + 3),
            upsert(Conversation(
                id: id(1, group: 0x9E),
                title: "Synthetisch",
                createdAt: base,
                selection: ModelSelection(providerID: id(1, group: 0x9C), modelID: "modell-synth")
            ), device: device, time: time + 4),
            upsert(ChatMessage(
                id: id(1, group: 0x9F),
                conversationID: id(1, group: 0x9E),
                index: 0,
                role: .user,
                parts: [.text("Synthetisch")],
                origin: nil,
                opaque: nil
            ), device: device, time: time + 5),
        ]
    }
}
