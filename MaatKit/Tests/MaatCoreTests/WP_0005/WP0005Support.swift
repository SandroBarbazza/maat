import Foundation
import Testing
import MaatCore
import MaatFakes

// Gemeinsame Hilfen der Tests von v1/WP_0005. Nur synthetische Daten.

enum WP0005Time {
    static let calendar = TestClock.zurich

    /// Lokale Zeit Europe/Zurich. Fällt bei ungültigen Angaben nie mit einem Abbruch aus.
    static func date(
        _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0,
        sourceLocation: SourceLocation = #_sourceLocation
    ) -> Date {
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        guard let value = calendar.date(from: components) else {
            Issue.record("Ungültiges Datum \(year)-\(month)-\(day)", sourceLocation: sourceLocation)
            return Date(timeIntervalSince1970: 0)
        }
        return value
    }

    /// «Heute»: Montag, 7. Dezember 2026, 08:00 Uhr in Zürich.
    static var now: Date { date(2026, 12, 7, 8) }

    static func adding(days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date.addingTimeInterval(Double(days) * 86_400)
    }

    static func day(_ date: Date) -> DayKey {
        DayKey(date, calendar: calendar)
    }

    static func startOfDay(_ year: Int, _ month: Int, _ day: Int) -> Date {
        date(year, month, day)
    }
}

enum WP0005Fixture {
    static let sourceA = "wp0005-quelle-a"
    static let sourceB = "wp0005-quelle-b"

    static func calendar(
        _ id: String, _ entity: AppleEntity, source: String = sourceA, writable: Bool = true
    ) -> AppleCalendar {
        AppleCalendar(id: id, sourceID: source, sourceTitle: "Quelle \(source)", entity: entity,
                      title: "Kalender \(id)", colorHex: nil, allowsModifications: writable)
    }

    /// Terminkalender `kal-a`, `kal-b` (Quelle A), `kal-c` (Quelle B), `kal-ro` (Quelle A, schreibgeschützt);
    /// Listen `liste-a`, `liste-b` (Quelle A), `liste-c` (Quelle B), `liste-ro` (Quelle A, schreibgeschützt).
    static let calendars: [AppleCalendar] = [
        calendar("kal-a", .event),
        calendar("kal-b", .event),
        calendar("kal-c", .event, source: sourceB),
        calendar("kal-ro", .event, writable: false),
        calendar("liste-a", .reminder),
        calendar("liste-b", .reminder),
        calendar("liste-c", .reminder, source: sourceB),
        calendar("liste-ro", .reminder, writable: false),
    ]

    static func daily(count: Int) -> RecurrenceRule {
        RecurrenceRule(frequency: .daily, interval: 1, weekdays: nil, endDate: nil, occurrenceCount: count)
    }
}

/// Eine In-Memory-Welt mit Engine und Registry. Optional sieht die Engine statt der In-Memory-Ports
/// einen Stellvertreter (`port`, `storePort`), der Lesefehler einspielen kann.
struct WP0005World: Sendable {
    let clock: TestClock
    let ids: SequentialIDGenerator
    let apple: InMemoryAppleData
    let store: InMemoryMaatStore
    let port: any AppleDataPort
    let storePort: any MaatStore
    let engine: PlanningEngine
    let registry: ItemRegistry

    static let deviceID = "wp0005-geraet"

    init(
        now: Date = WP0005Time.now,
        series: (any SeriesMaintaining)? = nil,
        wrapApple: (@Sendable (InMemoryAppleData) -> any AppleDataPort)? = nil,
        wrapStore: (@Sendable (InMemoryMaatStore) -> any MaatStore)? = nil
    ) async {
        let clock = TestClock(now)
        let ids = SequentialIDGenerator()
        let apple = InMemoryAppleData(clock: clock)
        for calendar in WP0005Fixture.calendars {
            await apple.addCalendar(calendar)
        }
        let store = InMemoryMaatStore(deviceID: Self.deviceID, clock: clock)
        let port = wrapApple?(apple) ?? apple
        let storePort = wrapStore?(store) ?? store
        self.clock = clock
        self.ids = ids
        self.apple = apple
        self.store = store
        self.port = port
        self.storePort = storePort
        self.engine = PlanningEngine(apple: port, store: storePort, clock: clock, ids: ids, series: series)
        self.registry = ItemRegistry(apple: port, store: storePort, clock: clock, ids: ids)
    }

    /// Eine zweite Engine auf denselben Ports (wie nach einem Neustart).
    func freshEngine(series: (any SeriesMaintaining)? = nil) -> PlanningEngine {
        PlanningEngine(apple: port, store: storePort, clock: clock, ids: ids, series: series)
    }

    // MARK: Apple-Bestand «von aussen»

    @discardableResult
    func event(
        _ title: String, calendar: String = "kal-a", start: Date = WP0005Time.date(2026, 12, 7, 10),
        minutes: Int = 60, allDay: Bool = false, recurrence: RecurrenceRule? = nil
    ) async -> MaatCore.AppleEvent {
        await apple.externalCreateEvent(EventDraft(
            calendarID: calendar, title: title, start: start, end: start.addingTimeInterval(Double(minutes) * 60),
            isAllDay: allDay, location: nil, notes: nil, recurrence: recurrence
        ))
    }

    @discardableResult
    func reminder(_ title: String, list: String = "liste-a", due: DueDate? = nil) async -> AppleReminder {
        await apple.externalCreateReminder(ReminderDraft(
            calendarID: list, title: title, due: due, priority: 0, notes: nil, recurrence: nil
        ))
    }

    func rename(_ key: AppleItemKey, to title: String) async {
        switch key.entity {
        case .event:
            var patch = EventPatch()
            patch.title = .set(title)
            await apple.externalUpdateEvent(key, patch, span: .thisOccurrence)
        case .reminder:
            var patch = ReminderPatch()
            patch.title = .set(title)
            await apple.externalUpdateReminder(key, patch)
        }
    }

    func move(_ key: AppleItemKey, to calendarID: String) async {
        switch key.entity {
        case .event:
            var patch = EventPatch()
            patch.calendarID = .set(calendarID)
            await apple.externalUpdateEvent(key, patch, span: .thisAndFuture)
        case .reminder:
            var patch = ReminderPatch()
            patch.calendarID = .set(calendarID)
            await apple.externalUpdateReminder(key, patch)
        }
    }

    func complete(_ key: AppleItemKey, at date: Date? = nil) async {
        var patch = ReminderPatch()
        patch.isCompleted = .set(true)
        if let date {
            patch.completionDate = .set(date)
        }
        await apple.externalUpdateReminder(key, patch)
    }

    /// Aktueller Rohschlüssel einer Erinnerung mit dieser externen Kennung in dieser Liste.
    func currentReminderKey(externalID: String?, list: String) async -> AppleItemKey? {
        await apple.storedReminders().first { $0.key.externalID == externalID && $0.key.calendarID == list }?.key
    }

    /// Aktueller Rohschlüssel eines Termins (Einzeltermin oder Stamm) mit dieser externen Kennung in diesem Kalender.
    func currentEventKey(externalID: String?, calendar: String) async -> AppleItemKey? {
        await apple.storedEvents().first {
            $0.key.externalID == externalID && $0.key.calendarID == calendar && $0.key.occurrenceDate == nil
        }?.key
    }

    // MARK: maat-Daten direkt im Store

    func put(_ records: [any MaatRecord]) async throws {
        try await store.apply(records.map { RecordChange.upsert($0) })
    }

    /// Legt einen verknüpften Datensatz für einen Apple-Eintrag an.
    @discardableResult
    func link(
        _ key: AppleItemKey, title: String, isWorkBlock: Bool = false, isDeadline: Bool = false,
        parentID: MaatID? = nil, seriesID: MaatID? = nil, startedAt: Date? = nil, isCompleted: Bool = false
    ) async throws -> ItemRecord {
        let record = ItemRecord(
            id: ids.next(), ref: key, state: .linked,
            lastKnown: ItemFingerprint(title: title, calendarID: key.calendarID, date: nil, isCompleted: isCompleted),
            isWorkBlock: isWorkBlock, isDeadline: isDeadline, parentID: parentID, seriesID: seriesID,
            startedAt: startedAt, createdAt: clock.now()
        )
        try await put([record])
        return record
    }

    func area(_ name: String, sortIndex: Int = 0) async throws -> Area {
        let area = Area(id: ids.next(), name: name, sortIndex: sortIndex)
        try await put([area])
        return area
    }

    func source(_ area: Area, calendarID: String, entity: AppleEntity) async throws {
        try await put([AreaSource(id: ids.next(), areaID: area.id, calendarID: calendarID, entity: entity)])
    }

    func assign(_ record: ItemRecord, to area: Area) async throws {
        try await put([AreaAssignment(id: ids.next(), areaID: area.id, itemID: record.id)])
    }

    /// Bucht eine Sitzung von `minutes` Minuten auf die Aufgabe (Start und Stopp), endend jetzt.
    func book(_ record: ItemRecord, minutes: Int) async throws {
        let session = WorkSession(id: ids.next(), blockItemID: nil, plannedMinutes: nil,
                                  createdAt: clock.now().addingTimeInterval(Double(-minutes) * 60))
        let start = SessionEvent(id: ids.next(), sessionID: session.id, kind: .start, taskItemID: record.id,
                                 at: clock.now().addingTimeInterval(Double(-minutes) * 60), deviceID: Self.deviceID)
        let stop = SessionEvent(id: ids.next(), sessionID: session.id, kind: .stop, taskItemID: record.id,
                                at: clock.now(), deviceID: Self.deviceID)
        try await put([session, start, stop])
    }

    /// Gebuchte Sekunden laut `TimeLedger` über alle gespeicherten Sitzungsereignisse (Stub bis WP_0009: 0).
    func ledgerSeconds(_ recordID: MaatID) async throws -> Int {
        let events = try await store.all(SessionEvent.self)
        return TimeLedger.bookedSeconds(byTask: events, now: clock.now())[recordID] ?? 0
    }

    func stored(_ id: MaatID) async throws -> ItemRecord? {
        try await store.get(ItemRecord.self, id: id)
    }

    func journalCount() async throws -> Int {
        try await store.journal(after: 0).count
    }

    /// Alle maat-Daten ausser dem Feld `state` der Datensätze, zum Vergleich «unverändert».
    func maatData() async throws -> WP0005MaatData {
        var items = try await store.all(ItemRecord.self)
        for index in items.indices {
            items[index].state = .linked
        }
        return WP0005MaatData(
            items: items,
            areas: try await store.all(Area.self),
            sources: try await store.all(AreaSource.self),
            assignments: try await store.all(AreaAssignment.self),
            blockTasks: try await store.all(BlockTask.self),
            deadlineLinks: try await store.all(DeadlineLink.self),
            dependencies: try await store.all(Dependency.self),
            earmarks: try await store.all(Earmark.self),
            estimates: try await store.all(Estimate.self),
            series: try await store.all(RecurringSeries.self),
            sessions: try await store.all(WorkSession.self),
            sessionEvents: try await store.all(SessionEvent.self)
        )
    }
}

struct WP0005MaatData: Equatable {
    var items: [ItemRecord]
    var areas: [Area]
    var sources: [AreaSource]
    var assignments: [AreaAssignment]
    var blockTasks: [BlockTask]
    var deadlineLinks: [DeadlineLink]
    var dependencies: [Dependency]
    var earmarks: [Earmark]
    var estimates: [Estimate]
    var series: [RecurringSeries]
    var sessions: [WorkSession]
    var sessionEvents: [SessionEvent]
}

extension PlanningSnapshot {
    func wp0005Item(_ id: PlanItemID) -> PlanItem? {
        items.first { $0.id == id }
    }

    func wp0005History(_ id: PlanItemID) -> PlanItem? {
        history.first { $0.id == id }
    }

    /// Alle Einträge in `items`, deren Apple-Eintrag diese lokale Kennung trägt.
    func wp0005Items(localID: String) -> [PlanItem] {
        items.filter { ($0.event?.key.localID ?? $0.reminder?.key.localID) == localID }
    }

    func wp0005Items(titled title: String) -> [PlanItem] {
        items.filter { $0.title == title }
    }

    func wp0005HasIssue(_ issue: PlanningIssue) -> Bool {
        issues.contains(issue)
    }

    var wp0005LoadFailed: Bool {
        issues.contains { if case .loadFailed = $0 { return true } else { return false } }
    }
}

/// Name des Falls eines `MaatError` ohne Nachricht.
func wp0005Case(_ error: MaatError?) -> String {
    guard let error else { return "kein Fehler" }
    switch error {
    case .notImplemented: return "notImplemented"
    case .accessDenied: return "accessDenied"
    case .readOnly: return "readOnly"
    case .notFound: return "notFound"
    case .ambiguous: return "ambiguous"
    case .saveFailed: return "saveFailed"
    case .invalidInput: return "invalidInput"
    case .policyDenied: return "policyDenied"
    case .stale: return "stale"
    case .persistence: return "persistence"
    case .unavailable: return "unavailable"
    }
}

/// Führt `body` aus und liefert den Fall des geworfenen `MaatError` («kein Fehler», «anderer Fehler»).
func wp0005ErrorCase<T>(_ body: () async throws -> T) async -> String {
    do {
        _ = try await body()
        return "kein Fehler"
    } catch let error as MaatError {
        return wp0005Case(error)
    } catch {
        return "anderer Fehler"
    }
}

/// Wartet, bis `condition` gilt; `false` nach `timeout` (Fehlschlag, nie Hänger).
func wp0005Eventually(
    timeout: Duration = .seconds(10), _ condition: @Sendable () async throws -> Bool
) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while clock.now < deadline {
        if (try? await condition()) == true { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return (try? await condition()) == true
}

actor WP0005Collector<Element: Sendable> {
    private(set) var items: [Element] = []
    private(set) var finished = false

    func add(_ element: Element) { items.append(element) }
    func finish() { finished = true }
}

/// Liest einen Strom im Hintergrund mit. Das Abonnement entsteht vor dem Auslöser; `waitFor` wartet auf ein
/// passendes Element. Ein beendeter Strom oder eine Frist ohne Treffer zählt als Fehlschlag, nie als Hänger.
final class WP0005StreamProbe<Element: Sendable>: Sendable {
    let collector = WP0005Collector<Element>()
    private let task: Task<Void, Never>

    init(_ stream: AsyncStream<Element>) {
        let collector = self.collector
        task = Task {
            for await element in stream {
                await collector.add(element)
            }
            await collector.finish()
        }
    }

    deinit { task.cancel() }

    func waitFor(timeout: Duration = .seconds(10), _ predicate: @Sendable (Element) -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if await collector.items.contains(where: predicate) { return true }
            if await collector.finished { return await collector.items.contains(where: predicate) }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    func items() async -> [Element] { await collector.items }

    func cancel() { task.cancel() }
}

/// Stellvertreter für `AppleDataPort`, der Listenlesungen auf Wunsch scheitern lässt; sonst reicht er durch.
actor WP0005FlakyApple: AppleDataPort {
    private let inner: InMemoryAppleData
    private var failEvents = false
    private var failReminders = false

    init(_ inner: InMemoryAppleData) {
        self.inner = inner
    }

    func setFailures(events: Bool, reminders: Bool) {
        failEvents = events
        failReminders = reminders
    }

    func accessState(for entity: AppleEntity) async -> AccessState { await inner.accessState(for: entity) }
    func requestAccess(for entity: AppleEntity) async throws -> AccessState { try await inner.requestAccess(for: entity) }
    func calendars(for entity: AppleEntity) async throws -> [AppleCalendar] { try await inner.calendars(for: entity) }
    func defaultCalendarID(for entity: AppleEntity) async throws -> String? { try await inner.defaultCalendarID(for: entity) }

    func events(in interval: DateInterval, calendarIDs: Set<String>?) async throws -> [MaatCore.AppleEvent] {
        if failEvents { throw MaatError.unavailable("WP0005: Termine nicht lesbar") }
        return try await inner.events(in: interval, calendarIDs: calendarIDs)
    }

    func reminders(_ query: ReminderQuery) async throws -> [AppleReminder] {
        if failReminders { throw MaatError.unavailable("WP0005: Erinnerungen nicht lesbar") }
        return try await inner.reminders(query)
    }

    func event(for key: AppleItemKey) async throws -> MaatCore.AppleEvent? {
        if failEvents { throw MaatError.unavailable("WP0005: Termine nicht lesbar") }
        return try await inner.event(for: key)
    }

    func reminder(for key: AppleItemKey) async throws -> AppleReminder? {
        if failReminders { throw MaatError.unavailable("WP0005: Erinnerungen nicht lesbar") }
        return try await inner.reminder(for: key)
    }

    func keys(withExternalID externalID: String, entity: AppleEntity) async throws -> [AppleItemKey] {
        if (entity == .event && failEvents) || (entity == .reminder && failReminders) {
            throw MaatError.unavailable("WP0005: Kennungen nicht lesbar")
        }
        return try await inner.keys(withExternalID: externalID, entity: entity)
    }

    func createEvent(_ draft: EventDraft) async throws -> MaatCore.AppleEvent { try await inner.createEvent(draft) }
    func updateEvent(_ key: AppleItemKey, patch: EventPatch, span: SeriesSpan) async throws -> MaatCore.AppleEvent {
        try await inner.updateEvent(key, patch: patch, span: span)
    }
    func deleteEvent(_ key: AppleItemKey, span: SeriesSpan) async throws { try await inner.deleteEvent(key, span: span) }
    func createReminder(_ draft: ReminderDraft) async throws -> AppleReminder { try await inner.createReminder(draft) }
    func updateReminder(_ key: AppleItemKey, patch: ReminderPatch) async throws -> AppleReminder {
        try await inner.updateReminder(key, patch: patch)
    }
    func deleteReminder(_ key: AppleItemKey) async throws { try await inner.deleteReminder(key) }
    func changes() async -> AsyncStream<Void> { await inner.changes() }
}

/// Stellvertreter für `MaatStore`, dessen Lesen auf Wunsch scheitert; sonst reicht er durch.
actor WP0005FlakyStore: MaatStore {
    private let inner: InMemoryMaatStore
    private var failReads = false

    init(_ inner: InMemoryMaatStore) {
        self.inner = inner
    }

    func setFailReads(_ fail: Bool) {
        failReads = fail
    }

    func all<R: MaatRecord>(_ type: R.Type) async throws -> [R] {
        if failReads { throw MaatError.persistence("WP0005: Speicher nicht lesbar") }
        return try await inner.all(type)
    }

    func get<R: MaatRecord>(_ type: R.Type, id: MaatID) async throws -> R? {
        if failReads { throw MaatError.persistence("WP0005: Speicher nicht lesbar") }
        return try await inner.get(type, id: id)
    }

    func apply(_ changes: [RecordChange]) async throws { try await inner.apply(changes) }
    func journal(after sequence: Int64) async throws -> [ChangeEntry] { try await inner.journal(after: sequence) }
    func changes() async -> AsyncStream<Set<RecordKind>> { await inner.changes() }
    func deviceID() async -> String { await inner.deviceID() }
}

/// Test-Double für `SeriesMaintaining`: zählt Aufrufe, führt beim ersten Aufruf eine Änderung aus und meldet
/// beim ersten Aufruf `firstResult`, danach `false`.
actor WP0005SeriesDouble: SeriesMaintaining {
    private(set) var calls = 0
    private let firstResult: Bool
    private let onFirstCall: (@Sendable () async -> Void)?

    init(firstResult: Bool, onFirstCall: (@Sendable () async -> Void)? = nil) {
        self.firstResult = firstResult
        self.onFirstCall = onFirstCall
    }

    func maintain() async throws -> Bool {
        calls += 1
        guard calls == 1 else { return false }
        if let onFirstCall {
            await onFirstCall()
        }
        return firstResult
    }
}

/// Baut Plan-Einträge für die reinen Projektionen.
enum WP0005Make {
    static func key(_ entity: AppleEntity, _ name: String, calendarID: String? = nil) -> AppleItemKey {
        AppleItemKey(entity: entity, localID: "wp0005-\(name)", externalID: "wp0005-x-\(name)",
                     calendarID: calendarID ?? (entity == .event ? "kal-a" : "liste-a"),
                     sourceID: WP0005Fixture.sourceA)
    }

    static func eventItem(
        _ title: String, start: Date, end: Date, allDay: Bool = false, isDeadline: Bool = false,
        areas: Set<MaatID> = [], booked: Int = 0, linkState: LinkState = .linked
    ) -> PlanItem {
        let key = key(.event, title)
        let event = MaatCore.AppleEvent(key: key, title: title, start: start, end: end, isAllDay: allDay,
                                        location: nil, notes: nil, recurrence: nil, isDetached: false,
                                        hasAlarms: false, lastModified: nil)
        return PlanItem(id: .apple(key), entity: .event, title: title, event: event, reminder: nil, record: nil,
                        linkState: linkState, calendarID: key.calendarID, isReadOnly: false, areaIDs: areas,
                        isWorkBlock: false, isDeadline: isDeadline, parent: nil, children: [], checklist: [],
                        blocks: [], deadline: nil, deadlineMembers: [], blockers: [], kanban: nil, earmarks: [],
                        progress: nil, estimateMinutes: nil, bookedSeconds: booked, series: nil)
    }

    static func reminderItem(
        _ title: String, due: DueDate? = nil, completed: Bool = false, earmarks: [DayKey] = [],
        kanban: KanbanColumn? = nil, isDeadline: Bool = false, areas: Set<MaatID> = [], booked: Int = 0,
        linkState: LinkState = .linked
    ) -> PlanItem {
        let key = key(.reminder, title)
        let reminder = AppleReminder(key: key, title: title, due: due, priority: 0, isCompleted: completed,
                                     completionDate: completed ? WP0005Time.now : nil, notes: nil, recurrence: nil,
                                     hasAlarms: false, creationDate: nil, lastModified: nil)
        return PlanItem(id: .apple(key), entity: .reminder, title: title, event: nil, reminder: reminder,
                        record: nil, linkState: linkState, calendarID: key.calendarID, isReadOnly: false,
                        areaIDs: areas, isWorkBlock: false, isDeadline: isDeadline, parent: nil, children: [],
                        checklist: [], blocks: [], deadline: nil, deadlineMembers: [], blockers: [],
                        kanban: kanban ?? (completed ? .done : .open), earmarks: earmarks, progress: nil,
                        estimateMinutes: nil, bookedSeconds: booked, series: nil)
    }

    static func snapshot(items: [PlanItem], history: [PlanItem] = []) -> PlanningSnapshot {
        var snapshot = PlanningSnapshot.empty
        snapshot.generatedAt = WP0005Time.now
        snapshot.items = items
        snapshot.history = history
        return snapshot
    }
}
