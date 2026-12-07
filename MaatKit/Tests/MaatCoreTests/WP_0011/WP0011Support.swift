import Foundation
import Testing
import MaatCore
import MaatFakes

// Gemeinsame Hilfen der Tests von WP_0011 (wiederkehrende Aufgaben). Nur synthetische Daten.

enum WP0011Time {
    static let calendar = TestClock.zurich

    /// Lokale Zeit in Europe/Zurich.
    static func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
        try local(year, month, day, hour, minute, in: calendar)
    }

    static func local(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, in calendar: Calendar) throws -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = 0
        return try #require(calendar.date(from: components))
    }

    /// Fälligkeit ohne Uhrzeit: lokaler Tagesbeginn.
    static func dayDue(_ year: Int, _ month: Int, _ day: Int) throws -> DueDate {
        DueDate(date: try at(year, month, day), hasTime: false)
    }

    static func timedDue(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> DueDate {
        DueDate(date: try at(year, month, day, hour, minute), hasTime: true)
    }
}

/// Wöchentlich am Dienstag (1 = Sonntag … 7 = Samstag).
let wp0011WeeklyTuesday = RecurrenceRule(frequency: .weekly, interval: 1, weekdays: [3])
let wp0011WeeklyAfterCompletion = RecurrenceInterval(value: 1, unit: .weekly)

/// Szenarien für Tests, die beide Serienarten und beide Formen des Weiterrückens abdecken.
enum WP0011Scenario: Sendable, CustomTestStringConvertible {
    case calendar(ReminderRollMode)
    case afterCompletion

    var testDescription: String {
        switch self {
        case .calendar(.spawnsNext): "nach Kalender, neues Objekt"
        case .calendar(.advancesInPlace): "nach Kalender, gleiches Objekt"
        case .afterCompletion: "ab Erledigung"
        }
    }

    var rollMode: ReminderRollMode {
        if case .calendar(let mode) = self { return mode }
        return .spawnsNext
    }

    static let all: [WP0011Scenario] = [.calendar(.spawnsNext), .calendar(.advancesInPlace), .afterCompletion]
}

/// Store-Hülle um `InMemoryMaatStore`: kann das erste `apply` scheitern lassen, das einen neuen
/// `ItemRecord` anlegt (Abbruch nach dem Anlegen in Apple, vor dem abschliessenden Speichern).
actor WP0011Store: MaatStore {
    let inner: InMemoryMaatStore
    private var failingNewItemMessage: String?

    init(inner: InMemoryMaatStore) {
        self.inner = inner
    }

    func failNextApplyCreatingItem(_ message: String?) {
        failingNewItemMessage = message
    }

    func all<R: MaatRecord>(_ type: R.Type) async throws -> [R] {
        try await inner.all(type)
    }

    func get<R: MaatRecord>(_ type: R.Type, id: MaatID) async throws -> R? {
        try await inner.get(type, id: id)
    }

    func apply(_ changes: [RecordChange]) async throws {
        if let message = failingNewItemMessage {
            for change in changes {
                guard case .upsert(let record) = change, let item = record as? ItemRecord else { continue }
                if try await inner.get(ItemRecord.self, id: item.id) == nil {
                    failingNewItemMessage = nil
                    throw MaatError.persistence(message)
                }
            }
        }
        try await inner.apply(changes)
    }

    func journal(after sequence: Int64) async throws -> [ChangeEntry] {
        try await inner.journal(after: sequence)
    }

    func changes() async -> AsyncStream<Set<RecordKind>> {
        await inner.changes()
    }

    func deviceID() async -> String {
        await inner.deviceID()
    }
}

/// Ergebnis eines `maintain()`-Laufs mit den beobachteten Änderungen.
struct WP0011Run {
    var changed: Bool
    var appleWrites: Int
    var journalEntries: Int
    var reminderCount: Int

    var observedChange: Bool { appleWrites > 0 || journalEntries > 0 }
}

/// In-Memory-Welt mit echter `PlanningEngine` (mit `SeriesService`), `PlanningOperations`,
/// `ItemRegistry` und `TimerService`.
struct WP0011World {
    static let source = "wp11-lokal"
    static let homeList = AppleCalendar(
        id: "wp11-haushalt", sourceID: source, sourceTitle: "Lokal", entity: .reminder,
        title: "Haushalt", allowsModifications: true
    )
    static let otherList = AppleCalendar(
        id: "wp11-diverses", sourceID: source, sourceTitle: "Lokal", entity: .reminder,
        title: "Diverses", allowsModifications: true
    )
    static let workCalendar = AppleCalendar(
        id: "wp11-arbeit", sourceID: source, sourceTitle: "Lokal", entity: .event,
        title: "Arbeit", allowsModifications: true
    )

    let clock: TestClock
    let ids: SequentialIDGenerator
    let apple: InMemoryAppleData
    let store: WP0011Store
    let series: SeriesService
    let engine: PlanningEngine
    let registry: ItemRegistry
    let ops: PlanningOperations
    let timer: TimerService

    static func make(rollMode: ReminderRollMode = .spawnsNext, now: Date? = nil) async throws -> WP0011World {
        let start = try now ?? WP0011Time.at(2026, 12, 7, 8, 0)
        let clock = TestClock(start)
        let ids = SequentialIDGenerator()
        let apple = InMemoryAppleData(clock: clock)
        for calendar in [homeList, otherList, workCalendar] {
            await apple.addCalendar(calendar)
        }
        await apple.setDefaultCalendar(workCalendar.id, for: .event)
        await apple.setDefaultCalendar(homeList.id, for: .reminder)
        await apple.setReminderRollMode(rollMode)
        let store = WP0011Store(inner: InMemoryMaatStore(deviceID: "wp11-geraet", clock: clock))
        let series = SeriesService(apple: apple, store: store, clock: clock, ids: ids)
        let engine = PlanningEngine(apple: apple, store: store, clock: clock, ids: ids, series: series)
        let registry = ItemRegistry(apple: apple, store: store, clock: clock, ids: ids)
        let ops = PlanningOperations(apple: apple, store: store, registry: registry, reading: engine, clock: clock, ids: ids)
        let rescheduling = RescheduleService(reading: engine, apple: apple, settings: .standard, clock: clock, ids: ids)
        let timer = TimerService(store: store, registry: registry, reading: engine, rescheduling: rescheduling, clock: clock, ids: ids)
        return WP0011World(
            clock: clock, ids: ids, apple: apple, store: store, series: series,
            engine: engine, registry: registry, ops: ops, timer: timer
        )
    }

    // MARK: Ablauf

    func set(_ date: Date) {
        clock.set(date)
    }

    /// Führt `maintain()` aus und misst Apple-Schreibzugriffe von maat und neue Journaleinträge.
    func maintain() async throws -> WP0011Run {
        let writesBefore = await apple.writeCount()
        let journalBefore = try await store.journal(after: 0).count
        let changed = try await series.maintain()
        let writesAfter = await apple.writeCount()
        let journalAfter = try await store.journal(after: 0).count
        return WP0011Run(
            changed: changed,
            appleWrites: writesAfter - writesBefore,
            journalEntries: journalAfter - journalBefore,
            reminderCount: await apple.storedReminders().count
        )
    }

    /// Wie `maintain()`, ein geworfener Fehler wird nicht ausgewertet (Abbruch beim Speichern).
    func maintainIgnoringError() async throws -> (appleWrites: Int, journalEntries: Int) {
        let writesBefore = await apple.writeCount()
        let journalBefore = try await store.journal(after: 0).count
        _ = try? await series.maintain()
        let writesAfter = await apple.writeCount()
        let journalAfter = try await store.journal(after: 0).count
        return (writesAfter - writesBefore, journalAfter - journalBefore)
    }

    // MARK: Bestand

    func addArea(_ name: String) async throws -> MaatID {
        let id = MaatID()
        try await store.apply([.upsert(Area(id: id, name: name, sortIndex: 0))])
        return id
    }

    /// Aufgabe über `PlanningOperations` mit Wiederholung; prüft die Voraussetzungen der Anlage.
    func createSeriesTask(
        _ title: String,
        due: DueDate,
        recurrence: TaskRecurrence,
        list: AppleCalendar = WP0011World.homeList,
        areaID: MaatID? = nil,
        estimateMinutes: Int? = nil,
        earmark: DayKey? = nil,
        priority: Int = 0,
        notes: String? = nil
    ) async throws -> (id: MaatID, key: AppleItemKey, seriesID: MaatID) {
        let created = try await ops.createTask(TaskDraft(
            title: title,
            listID: list.id,
            due: due,
            priority: priority,
            notes: notes,
            recurrence: recurrence,
            areaID: areaID,
            earmark: earmark,
            estimateMinutes: estimateMinutes,
            isDeadline: false
        ))
        guard case .record(let id) = created else {
            Issue.record("Voraussetzung: createTask liefert eine Datensatz-ID")
            throw MaatError.invalidInput("Voraussetzung verletzt")
        }
        let record = try #require(try await store.get(ItemRecord.self, id: id), "Voraussetzung: Datensatz angelegt")
        let seriesID = try #require(record.seriesID, "Voraussetzung: Datensatz trägt die Serie")
        let stored = try #require(try await store.get(RecurringSeries.self, id: seriesID), "Voraussetzung: Serie angelegt")
        #expect(stored.recurrence == recurrence, "Voraussetzung: Wiederholung der Serie")
        #expect(stored.currentItemID == id, "Voraussetzung: aktuelles Vorkommen")
        #expect(stored.currentDue == due, "Voraussetzung: aktuelle Fälligkeit")
        #expect(stored.pendingFollowUp == nil, "Voraussetzung: keine ausstehende Folge")
        let reminder = try #require(try await apple.reminder(for: record.ref), "Voraussetzung: Erinnerung in Apple")
        #expect(reminder.due == due, "Voraussetzung: Fälligkeit in Apple")
        #expect(reminder.isCompleted == false, "Voraussetzung: offen")
        switch recurrence {
        case .calendar(let rule):
            #expect(reminder.recurrence == rule, "Voraussetzung: native Regel gesetzt")
        case .afterCompletion:
            #expect(reminder.recurrence == nil, "Voraussetzung: ohne native Regel")
        }
        return (id, record.ref, seriesID)
    }

    /// Erledigt eine Erinnerung «von aussen» zum angegebenen Zeitpunkt (Uhr wird gesetzt).
    func completeExternally(_ key: AppleItemKey, at date: Date, withoutCompletionDate: Bool = false) async throws {
        clock.set(date)
        var patch = ReminderPatch()
        patch.isCompleted = .set(true)
        if withoutCompletionDate {
            patch.completionDate = .set(nil)
        }
        await apple.externalUpdateReminder(key, patch)
    }

    /// Prüft das Weiterrücken der nativen Serie in Apple und liefert die offene Erinnerung.
    func expectNativeRoll(original key: AppleItemKey, title: String, nextDue: DueDate, mode: ReminderRollMode) async throws -> AppleReminder {
        let all = await apple.storedReminders().filter { $0.title == title }
        #expect(all.count == 2, "Voraussetzung: Serie in Apple weitergerückt")
        let open = all.filter { !$0.isCompleted }
        #expect(open.count == 1, "Voraussetzung: genau eine offene Erinnerung der Serie")
        let next = try #require(open.first, "Voraussetzung: nächstes Vorkommen sichtbar")
        #expect(next.due == nextDue, "Voraussetzung: nächste Fälligkeit in Apple")
        switch mode {
        case .spawnsNext:
            #expect(next.key.localID != key.localID, "Voraussetzung: neues Objekt")
        case .advancesInPlace:
            #expect(next.key.localID == key.localID, "Voraussetzung: gleiches Objekt rückt vor")
        }
        return next
    }

    func record(_ id: MaatID) async throws -> ItemRecord? {
        try await store.get(ItemRecord.self, id: id)
    }

    func seriesRecord(_ id: MaatID) async throws -> RecurringSeries? {
        try await store.get(RecurringSeries.self, id: id)
    }

    func records(withLocalID localID: String) async throws -> [ItemRecord] {
        try await store.all(ItemRecord.self).filter { $0.ref.localID == localID }
    }

    func reminders(titled title: String) async -> [AppleReminder] {
        await apple.storedReminders().filter { $0.title == title }
    }

    func openReminders(titled title: String) async -> [AppleReminder] {
        await reminders(titled: title).filter { !$0.isCompleted }
    }

    func areaIDs(of item: MaatID) async throws -> Set<MaatID> {
        Set(try await store.all(AreaAssignment.self).filter { $0.itemID == item }.map(\.areaID))
    }

    func estimates(of item: MaatID) async throws -> [Estimate] {
        try await store.all(Estimate.self).filter { $0.itemID == item }
    }

    /// Schreibt einen geänderten Datensatz direkt in den Speicher (Ausgangslagen).
    func overwrite<R: MaatRecord>(_ record: R) async throws {
        try await store.apply([.upsert(record)])
    }

    /// Arbeitsblock im Kalender «Arbeit» mit Datensatz und Blockverknüpfung zu einer Aufgabe.
    func addBlock(_ title: String, start: Date, end: Date, task: MaatID) async throws -> MaatID {
        let event = await apple.externalCreateEvent(EventDraft(
            calendarID: Self.workCalendar.id, title: title, start: start, end: end, isAllDay: false
        ))
        let id = MaatID()
        try await store.apply([
            .upsert(ItemRecord(
                id: id,
                ref: event.key,
                state: .linked,
                lastKnown: ItemFingerprint(title: title, calendarID: Self.workCalendar.id, date: start, isCompleted: false),
                isWorkBlock: true,
                isDeadline: false,
                createdAt: clock.now()
            )),
            .upsert(BlockTask(id: MaatID(), blockItemID: id, taskItemID: task, sortIndex: 0)),
        ])
        return id
    }
}

func wp0011IsDeleted(_ state: LinkState) -> Bool {
    if case .deleted = state { return true }
    return false
}
