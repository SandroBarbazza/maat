import Foundation
import Testing
import MaatCore
import MaatFakes

/// Punkt 13 «Kein Abbruch» für die In-Memory-Welt (C16). Platzhalterwerte werden bewusst nicht geprüft.
@Suite("WP_0001 Kein Abbruch: In-Memory-Welt", .timeLimit(.minutes(1)))
struct WP0001FakesNoTrapTests {
    private static let base = Date(timeIntervalSince1970: 1_796_626_800)   // 2026-12-07 07:00 UTC

    private static var recordTypes: [any MaatRecord.Type] {
        [
            Area.self, AreaSource.self, ItemRecord.self, AreaAssignment.self, BlockTask.self, DeadlineLink.self,
            Dependency.self, Earmark.self, Estimate.self, RecurringSeries.self, CalendarSetting.self, WorkSession.self,
            SessionEvent.self, ModelAccessPolicy.self, Proposal.self, Conversation.self, ChatMessage.self,
            ProviderConfig.self, AppSetting.self,
        ]
    }

    private static func probeReads<R: MaatRecord>(_ type: R.Type, store: any MaatStore) async {
        await WP0001Probe.returns("all \(R.self)") { try await store.all(type) }
        await WP0001Probe.returns("get \(R.self)") { try await store.get(type, id: MaatID()) }
    }

    private static func calendar(_ id: String, _ entity: AppleEntity) -> AppleCalendar {
        AppleCalendar(id: id, sourceID: "wp0001-source", sourceTitle: "WP0001 Quelle", entity: entity,
                      title: "WP0001 \(id)", colorHex: nil, allowsModifications: true)
    }

    private static func eventDraft() -> EventDraft {
        EventDraft(calendarID: "wp0001-calendar", title: "WP0001 Termin", start: base, end: base.addingTimeInterval(3_600),
                   isAllDay: false, location: nil, notes: nil, recurrence: nil)
    }

    private static func reminderDraft() -> ReminderDraft {
        ReminderDraft(calendarID: "wp0001-list", title: "WP0001 Erinnerung", due: DueDate(date: base, hasTime: true),
                      priority: 0, notes: nil,
                      recurrence: RecurrenceRule(frequency: .daily, interval: 1, weekdays: nil, endDate: nil,
                                                 occurrenceCount: nil))
    }

    @Test("InMemoryAppleData: Port- und Steuerungsmethoden kehren zurück")
    func inMemoryAppleData() async throws {
        let apple = InMemoryAppleData(clock: TestClock(Self.base))
        await apple.addCalendar(Self.calendar("wp0001-calendar", .event))
        await apple.addCalendar(Self.calendar("wp0001-calendar-2", .event))
        await apple.addCalendar(Self.calendar("wp0001-list", .reminder))
        await apple.setDefaultCalendar("wp0001-calendar", for: .event)
        await apple.setDefaultCalendar("wp0001-list", for: .reminder)
        await apple.setDefaultCalendar(nil, for: .reminder)
        await apple.setDefaultCalendar("wp0001-list", for: .reminder)
        for entity in AppleEntity.allCases {
            await apple.setAccess(.fullAccess, for: entity)
            await apple.setAccessAfterRequest(.fullAccess, for: entity)
        }
        await apple.setReminderRollMode(.advancesInPlace)
        await apple.setReminderRollMode(.spawnsNext)
        await apple.setMoveRegeneratesLocalID(false)
        await apple.setMoveRegeneratesLocalID(true)
        _ = await apple.changes()

        let window = DateInterval(start: Self.base.addingTimeInterval(-86_400), duration: 7 * 86_400)
        for entity in AppleEntity.allCases {
            _ = await apple.accessState(for: entity)
            await WP0001Probe.returns("requestAccess") { try await apple.requestAccess(for: entity) }
            await WP0001Probe.returns("calendars") { try await apple.calendars(for: entity) }
            await WP0001Probe.returns("defaultCalendarID") { try await apple.defaultCalendarID(for: entity) }
        }

        let external = await apple.externalCreateEvent(Self.eventDraft())
        let externalReminder = await apple.externalCreateReminder(Self.reminderDraft())
        var eventPatch = EventPatch()
        eventPatch.title = .set("WP0001 geändert")
        var reminderPatch = ReminderPatch()
        reminderPatch.notes = .set("WP0001 Notiz")
        await apple.externalUpdateEvent(external.key, eventPatch, span: .thisOccurrence)
        await apple.externalUpdateReminder(externalReminder.key, reminderPatch)
        let duplicate = await apple.duplicate(external.key, intoCalendar: "wp0001-calendar-2")

        await WP0001Probe.returns("events") { try await apple.events(in: window, calendarIDs: nil) }
        await WP0001Probe.returns("events gefiltert") { try await apple.events(in: window, calendarIDs: ["wp0001-calendar"]) }
        await WP0001Probe.returns("reminders offen") {
            try await apple.reminders(ReminderQuery(calendarIDs: nil, includeIncomplete: true, completedSince: nil))
        }
        await WP0001Probe.returns("reminders erledigt") {
            try await apple.reminders(ReminderQuery(calendarIDs: ["wp0001-list"], includeIncomplete: false,
                                                    completedSince: Self.base.addingTimeInterval(-30 * 86_400)))
        }
        await WP0001Probe.returns("event") { try await apple.event(for: external.key) }
        await WP0001Probe.returns("event Duplikat") { try await apple.event(for: duplicate) }
        await WP0001Probe.returns("reminder") { try await apple.reminder(for: externalReminder.key) }
        await WP0001Probe.returns("keys") {
            try await apple.keys(withExternalID: external.key.externalID ?? "wp0001-external", entity: .event)
        }
        await WP0001Probe.returns("keys unbekannt") { try await apple.keys(withExternalID: "wp0001-none", entity: .reminder) }

        await WP0001Probe.returns("createEvent") { try await apple.createEvent(Self.eventDraft()) }
        await WP0001Probe.returns("updateEvent") {
            try await apple.updateEvent(external.key, patch: eventPatch, span: .thisAndFuture)
        }
        await WP0001Probe.returns("createReminder") { try await apple.createReminder(Self.reminderDraft()) }
        await WP0001Probe.returns("updateReminder") {
            try await apple.updateReminder(externalReminder.key, patch: reminderPatch)
        }

        await apple.setNextSaveError("WP0001 Speicherfehler")
        await WP0001Probe.returns("createReminder mit Fehler") { try await apple.createReminder(Self.reminderDraft()) }
        await apple.setNextSaveError(nil)

        await apple.setCalendarAvailable("wp0001-calendar", false)
        await WP0001Probe.returns("events unzugänglich") { try await apple.events(in: window, calendarIDs: nil) }
        await apple.setCalendarAvailable("wp0001-calendar", true)

        await apple.setAccess(.denied, for: .event)
        await WP0001Probe.returns("events ohne Zugriff") { try await apple.events(in: window, calendarIDs: nil) }
        await apple.setAccess(.fullAccess, for: .event)

        await apple.regenerateLocalIDs(calendarID: "wp0001-calendar")
        await WP0001Probe.returns("deleteEvent") { try await apple.deleteEvent(duplicate, span: .thisOccurrence) }
        await WP0001Probe.returns("deleteReminder") { try await apple.deleteReminder(externalReminder.key) }
        await apple.externalDelete(external.key)

        _ = await apple.writeCount()
        _ = await apple.storedEvents()
        _ = await apple.storedReminders()
    }

    @Test("InMemoryMaatStore: alle öffentlichen Aufrufe kehren zurück")
    func inMemoryMaatStore() async throws {
        let store = InMemoryMaatStore(deviceID: "wp0001-device", clock: TestClock(Self.base))
        for type in Self.recordTypes {
            await Self.probeReads(type, store: store)
        }
        let area = Area(id: MaatID(), name: "WP0001 Bereich", colorName: nil, targetListID: nil, targetCalendarID: nil,
                        sortIndex: 0, archivedAt: nil)
        let setting = AppSetting(id: MaatID(), key: "wp0001.key", value: "wert")
        await WP0001Probe.returns("apply leer") { try await store.apply([]) }
        await WP0001Probe.returns("apply upsert") { try await store.apply([.upsert(area), .upsert(setting)]) }
        await WP0001Probe.returns("get Area") { try await store.get(Area.self, id: area.id) }
        await WP0001Probe.returns("apply delete") { try await store.apply([.delete(.area, area.id)]) }
        await store.setNextApplyError("WP0001 Speicherfehler")
        await WP0001Probe.returns("apply mit Fehler") { try await store.apply([.upsert(area)]) }
        await store.setNextApplyError(nil)
        await WP0001Probe.returns("journal 0") { try await store.journal(after: 0) }
        await WP0001Probe.returns("journal 1") { try await store.journal(after: 1) }
        _ = await store.changes()
        _ = await store.deviceID()
    }

    @Test("InMemoryCredentialStore: alle öffentlichen Aufrufe kehren zurück")
    func inMemoryCredentialStore() async {
        let credentials = InMemoryCredentialStore()
        await WP0001Probe.returns("secret leer") { try await credentials.secret(for: "wp0001.account") }
        await WP0001Probe.returns("setSecret") { try await credentials.setSecret("wp0001-dummy", for: "wp0001.account") }
        await WP0001Probe.returns("secret") { try await credentials.secret(for: "wp0001.account") }
        _ = await credentials.accounts()
        await WP0001Probe.returns("removeSecret") { try await credentials.removeSecret(for: "wp0001.account") }
        await WP0001Probe.returns("removeSecret unbekannt") { try await credentials.removeSecret(for: "wp0001.none") }
        _ = await credentials.accounts()
    }

    @Test("ScriptedModelProvider und ScriptedProviderFactory: alle öffentlichen Aufrufe kehren zurück")
    func scriptedProvider() async throws {
        let call = ToolCall(id: "c1", name: "maat_get_context", arguments: .object([:]))
        let provider = ScriptedModelProvider(
            models: [ModelInfo(id: "wp0001-model", displayName: "WP0001 Modell")],
            turns: [
                ScriptedTurn(events: [.textDelta("WP0001"), .toolCall(call), .completed(stop: .toolUse, opaque: nil)],
                             error: nil),
                ScriptedTurn(events: [.textDelta("WP0001")], error: .rateLimited),
            ]
        )
        let request = ModelRequest(modelID: "wp0001-model", system: "WP0001 System", messages: [], tools: [],
                                   maxOutputTokens: 256)
        await WP0001Probe.returns("listModels") { try await provider.listModels() }
        for _ in 0..<3 {   // der dritte Aufruf übersteigt das Skript
            let stream = provider.stream(request)
            await WP0001Probe.drain("stream", stream)
        }
        _ = provider.requests()

        let factory = ScriptedProviderFactory(provider: provider)
        let config = ProviderConfig(id: MaatID(), kind: .openAICompatible, name: "WP0001 Anbieter",
                                    baseURL: try #require(URL(string: "http://wp0001.local/v1")),
                                    credentialAccount: nil, defaultModelID: nil)
        for secret in [nil, "wp0001-dummy"] as [String?] {
            await WP0001Probe.returns("make") { try factory.make(config, secret: secret) }
        }
        _ = factory.received()
        _ = factory.receivedSecrets()
    }

    @Test("DemoWorld: Erzeugen, seed und Zugriff auf die Ports kehren zurück")
    func demoWorld() async throws {
        let clock = TestClock(Self.base)
        let world = DemoWorld(clock: clock, ids: SequentialIDGenerator())
        await WP0001Probe.returns("seed") { try await world.seed() }
        _ = await world.apple.storedEvents()
        _ = await world.apple.storedReminders()
        await WP0001Probe.returns("store") { try await world.store.all(Area.self) }
        _ = await world.credentials.accounts()
        _ = world.providerFactory.received()
    }
}
