import Foundation
import Testing
import MaatCore
import MaatFakes

// Hilfen der Tests von v1/WP_0008 (schreibende Planungsoperationen). Nur synthetische Daten,
// nur In-Memory-Ports, echte `PlanningEngine` und echte `ItemRegistry`.

/// Feste Zeitpunkte in Europe/Zurich.
enum WP0008Time {
    static let calendar = TestClock.zurich

    /// 2026-12-01 00:00 Europe/Zurich (MEZ, UTC+1); im Dezember kein Wechsel der Sommerzeit.
    static let decemberFirst: TimeInterval = 1_796_079_600

    /// Lokale Zeit im Dezember 2026; Tag 7 ist Montag, 8 Dienstag, 9 Mittwoch, 10 Donnerstag,
    /// 11 Freitag, 14 Montag.
    static func dec(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        Date(timeIntervalSince1970: decemberFirst + TimeInterval((day - 1) * 86_400 + hour * 3_600 + minute * 60))
    }

    /// «Heute» der Tests: Montag, 7. Dezember 2026, 09:00.
    static let now = dec(7, 9)

    /// Fälligkeit ohne Uhrzeit (lokaler Tagesbeginn).
    static func dueDay(_ day: Int) -> DueDate {
        DueDate(date: dec(day), hasTime: false)
    }

    static func dueAt(_ day: Int, _ hour: Int) -> DueDate {
        DueDate(date: dec(day, hour), hasTime: true)
    }

    static func dayKey(_ day: Int) -> DayKey {
        DayKey(year: 2026, month: 12, day: day)
    }

    /// Der ganze Dezember 2026.
    static let december = DateInterval(start: dec(1), end: dec(31, 23, 59))
}

/// Feste IDs für Datensätze, die der Test selbst anlegt (unterscheiden sich von `SequentialIDGenerator`).
enum WP0008IDs {
    static func fixed(_ n: UInt8) -> MaatID {
        MaatID(UUID(uuid: (0x08, 0x08, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, n)))
    }
}

/// Kalender und Listen der In-Memory-Welt. Beschreibbare in einer gemeinsamen Quelle.
enum WP0008Calendars {
    static let source = "wp8-quelle"
    static let subscriptions = "wp8-abos"

    static let events = AppleCalendar(
        id: "wp8-kalender", sourceID: source, sourceTitle: "WP8 Lokal", entity: .event,
        title: "WP8 Planung", allowsModifications: true
    )
    static let areaEvents = AppleCalendar(
        id: "wp8-kalender-bereich", sourceID: source, sourceTitle: "WP8 Lokal", entity: .event,
        title: "WP8 Bereichskalender", allowsModifications: true
    )
    static let otherEvents = AppleCalendar(
        id: "wp8-kalender-anders", sourceID: source, sourceTitle: "WP8 Lokal", entity: .event,
        title: "WP8 Anderer Kalender", allowsModifications: true
    )
    static let readOnlyEvents = AppleCalendar(
        id: "wp8-kalender-abo", sourceID: subscriptions, sourceTitle: "WP8 Abos", entity: .event,
        title: "WP8 Abo", allowsModifications: false
    )
    static let list = AppleCalendar(
        id: "wp8-liste", sourceID: source, sourceTitle: "WP8 Lokal", entity: .reminder,
        title: "WP8 Erinnerungen", allowsModifications: true
    )
    static let areaList = AppleCalendar(
        id: "wp8-liste-bereich", sourceID: source, sourceTitle: "WP8 Lokal", entity: .reminder,
        title: "WP8 Bereichsliste", allowsModifications: true
    )
    static let otherList = AppleCalendar(
        id: "wp8-liste-anders", sourceID: source, sourceTitle: "WP8 Lokal", entity: .reminder,
        title: "WP8 Andere Liste", allowsModifications: true
    )
    static let readOnlyList = AppleCalendar(
        id: "wp8-liste-abo", sourceID: subscriptions, sourceTitle: "WP8 Abos", entity: .reminder,
        title: "WP8 Geteilte Liste", allowsModifications: false
    )

    static let all = [events, areaEvents, otherEvents, readOnlyEvents, list, areaList, otherList, readOnlyList]
}

/// Ein schreibender Portaufruf, wie ihn `PlanningOperations` absetzt (auch gescheiterte Versuche).
enum WP0008Write: Sendable, Equatable {
    case createEvent(EventDraft)
    case updateEvent(AppleItemKey, EventPatch, SeriesSpan)
    case deleteEvent(AppleItemKey, SeriesSpan)
    case createReminder(ReminderDraft)
    case updateReminder(AppleItemKey, ReminderPatch)
    case deleteReminder(AppleItemKey)

    /// Lokale Kennung des Ziels; bei Neuanlage `nil`.
    var targetLocalID: String? {
        switch self {
        case .createEvent, .createReminder:
            return nil
        case .updateEvent(let key, _, _), .deleteEvent(let key, _), .updateReminder(let key, _), .deleteReminder(let key):
            return key.localID
        }
    }
}

/// Reicht alles an `InMemoryAppleData` durch und protokolliert die schreibenden Aufrufe.
actor WP0008SpyPort: AppleDataPort {
    let inner: InMemoryAppleData
    private var log: [WP0008Write] = []

    init(inner: InMemoryAppleData) {
        self.inner = inner
    }

    func writes() -> [WP0008Write] {
        log
    }

    func accessState(for entity: AppleEntity) async -> AccessState {
        await inner.accessState(for: entity)
    }

    func requestAccess(for entity: AppleEntity) async throws -> AccessState {
        try await inner.requestAccess(for: entity)
    }

    func calendars(for entity: AppleEntity) async throws -> [AppleCalendar] {
        try await inner.calendars(for: entity)
    }

    func defaultCalendarID(for entity: AppleEntity) async throws -> String? {
        try await inner.defaultCalendarID(for: entity)
    }

    func events(in interval: DateInterval, calendarIDs: Set<String>?) async throws -> [MaatCore.AppleEvent] {
        try await inner.events(in: interval, calendarIDs: calendarIDs)
    }

    func reminders(_ query: ReminderQuery) async throws -> [AppleReminder] {
        try await inner.reminders(query)
    }

    func event(for key: AppleItemKey) async throws -> MaatCore.AppleEvent? {
        try await inner.event(for: key)
    }

    func reminder(for key: AppleItemKey) async throws -> AppleReminder? {
        try await inner.reminder(for: key)
    }

    func keys(withExternalID externalID: String, entity: AppleEntity) async throws -> [AppleItemKey] {
        try await inner.keys(withExternalID: externalID, entity: entity)
    }

    func createEvent(_ draft: EventDraft) async throws -> MaatCore.AppleEvent {
        log.append(.createEvent(draft))
        return try await inner.createEvent(draft)
    }

    func updateEvent(_ key: AppleItemKey, patch: EventPatch, span: SeriesSpan) async throws -> MaatCore.AppleEvent {
        log.append(.updateEvent(key, patch, span))
        return try await inner.updateEvent(key, patch: patch, span: span)
    }

    func deleteEvent(_ key: AppleItemKey, span: SeriesSpan) async throws {
        log.append(.deleteEvent(key, span))
        try await inner.deleteEvent(key, span: span)
    }

    func createReminder(_ draft: ReminderDraft) async throws -> AppleReminder {
        log.append(.createReminder(draft))
        return try await inner.createReminder(draft)
    }

    func updateReminder(_ key: AppleItemKey, patch: ReminderPatch) async throws -> AppleReminder {
        log.append(.updateReminder(key, patch))
        return try await inner.updateReminder(key, patch: patch)
    }

    func deleteReminder(_ key: AppleItemKey) async throws {
        log.append(.deleteReminder(key))
        try await inner.deleteReminder(key)
    }

    func changes() async -> AsyncStream<Void> {
        await inner.changes()
    }
}

/// Reicht alles an `InMemoryMaatStore` durch und zählt die `apply`-Aufrufe mit Änderungen.
actor WP0008CountingStore: MaatStore {
    let inner: InMemoryMaatStore
    private var calls: [[RecordChange]] = []

    init(inner: InMemoryMaatStore) {
        self.inner = inner
    }

    /// Anzahl der `apply`-Aufrufe mit mindestens einer Änderung (auch gescheiterte).
    func applyCount() -> Int {
        calls.count
    }

    func all<R: MaatRecord>(_ type: R.Type) async throws -> [R] {
        try await inner.all(type)
    }

    func get<R: MaatRecord>(_ type: R.Type, id: MaatID) async throws -> R? {
        try await inner.get(type, id: id)
    }

    func apply(_ changes: [RecordChange]) async throws {
        if !changes.isEmpty {
            calls.append(changes)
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

/// Alle maat-Datensätze, die diese Operationen berühren können.
struct WP0008StoreDump: Equatable {
    var areas: [Area]
    var sources: [AreaSource]
    var items: [ItemRecord]
    var assignments: [AreaAssignment]
    var blockTasks: [BlockTask]
    var deadlineLinks: [DeadlineLink]
    var dependencies: [Dependency]
    var earmarks: [Earmark]
    var estimates: [Estimate]
    var series: [RecurringSeries]
    var calendarSettings: [CalendarSetting]
    var sessions: [WorkSession]
    var sessionEvents: [SessionEvent]
}

/// Apple-Bestand roh, maat-Daten, Journallänge und `apply`-Aufrufe der Operationen.
struct WP0008State: Equatable {
    var events: [MaatCore.AppleEvent]
    var reminders: [AppleReminder]
    var writeCount: Int
    var store: WP0008StoreDump
    var journalCount: Int
    var applyCount: Int
}

/// Die In-Memory-Welt eines Tests.
///
/// - `ops` schreibt über `spy` (protokolliert) in `apple` und über `counting` (zählt) in `store`.
/// - `registry` verwendet dieselben Wrapper wie `ops`.
/// - `engine` liest direkt aus `apple` und `store`; ihre eigenen Schreibvorgänge zählen nicht mit.
struct WP0008World {
    let clock: TestClock
    let ids: SequentialIDGenerator
    let apple: InMemoryAppleData
    let spy: WP0008SpyPort
    let store: InMemoryMaatStore
    let counting: WP0008CountingStore
    let engine: PlanningEngine
    let registry: ItemRegistry
    let ops: PlanningOperations

    static func make() async -> WP0008World {
        let clock = TestClock(WP0008Time.now)
        let ids = SequentialIDGenerator()
        let apple = InMemoryAppleData(clock: clock)
        for calendar in WP0008Calendars.all {
            await apple.addCalendar(calendar)
        }
        await apple.setDefaultCalendar(WP0008Calendars.events.id, for: .event)
        await apple.setDefaultCalendar(WP0008Calendars.list.id, for: .reminder)
        let spy = WP0008SpyPort(inner: apple)
        let store = InMemoryMaatStore(deviceID: "wp8-geraet", clock: clock)
        let counting = WP0008CountingStore(inner: store)
        let engine = PlanningEngine(apple: apple, store: store, clock: clock, ids: ids, series: nil)
        let registry = ItemRegistry(apple: spy, store: counting, clock: clock, ids: ids)
        let ops = PlanningOperations(
            apple: spy, store: counting, registry: registry, reading: engine, clock: clock, ids: ids
        )
        return WP0008World(
            clock: clock, ids: ids, apple: apple, spy: spy, store: store, counting: counting,
            engine: engine, registry: registry, ops: ops
        )
    }

    // MARK: Bestand «von aussen»

    func seedReminder(
        _ title: String,
        list: AppleCalendar = WP0008Calendars.list,
        due: DueDate? = nil,
        priority: Int = 0,
        notes: String? = nil,
        recurrence: RecurrenceRule? = nil
    ) async -> AppleReminder {
        await apple.externalCreateReminder(ReminderDraft(
            calendarID: list.id, title: title, due: due, priority: priority, notes: notes, recurrence: recurrence
        ))
    }

    func seedEvent(
        _ title: String,
        _ start: Date,
        _ end: Date,
        calendar: AppleCalendar = WP0008Calendars.events,
        location: String? = nil,
        notes: String? = nil,
        recurrence: RecurrenceRule? = nil
    ) async -> MaatCore.AppleEvent {
        await apple.externalCreateEvent(EventDraft(
            calendarID: calendar.id, title: title, start: start, end: end, isAllDay: false,
            location: location, notes: notes, recurrence: recurrence
        ))
    }

    // MARK: maat-Daten direkt (Ausgangslage, nicht über die Operationen)

    @discardableResult
    func seedArea(_ name: String, id: MaatID, targetList: String? = nil, targetCalendar: String? = nil) async throws -> Area {
        let area = Area(id: id, name: name, targetListID: targetList, targetCalendarID: targetCalendar, sortIndex: 0)
        try await store.apply([.upsert(area)])
        return area
    }

    /// Datensatz über die echte Registry (WP_0005).
    func record(_ key: AppleItemKey) async throws -> ItemRecord {
        try await registry.ensureRecord(for: .apple(key))
    }

    func put(_ records: [any MaatRecord]) async throws {
        try await store.apply(records.map { RecordChange.upsert($0) })
    }

    func itemRecord(_ id: MaatID) async throws -> ItemRecord? {
        try await store.get(ItemRecord.self, id: id)
    }

    // MARK: Beobachten

    @discardableResult
    func refresh() async throws -> PlanningSnapshot {
        try await engine.refresh()
    }

    func dump() async throws -> WP0008StoreDump {
        WP0008StoreDump(
            areas: try await store.all(Area.self),
            sources: try await store.all(AreaSource.self),
            items: try await store.all(ItemRecord.self),
            assignments: try await store.all(AreaAssignment.self),
            blockTasks: try await store.all(BlockTask.self),
            deadlineLinks: try await store.all(DeadlineLink.self),
            dependencies: try await store.all(Dependency.self),
            earmarks: try await store.all(Earmark.self),
            estimates: try await store.all(Estimate.self),
            series: try await store.all(RecurringSeries.self),
            calendarSettings: try await store.all(CalendarSetting.self),
            sessions: try await store.all(WorkSession.self),
            sessionEvents: try await store.all(SessionEvent.self)
        )
    }

    func state() async throws -> WP0008State {
        WP0008State(
            events: await apple.storedEvents(),
            reminders: await apple.storedReminders(),
            writeCount: await apple.writeCount(),
            store: try await dump(),
            journalCount: try await store.journal(after: 0).count,
            applyCount: await counting.applyCount()
        )
    }

    func applyCount() async -> Int {
        await counting.applyCount()
    }

    func writes() async -> [WP0008Write] {
        await spy.writes()
    }

    static func item(_ id: PlanItemID, in snapshot: PlanningSnapshot) -> PlanItem? {
        snapshot.items.first { $0.id == id }
    }

    static func item(titled title: String, in snapshot: PlanningSnapshot) -> PlanItem? {
        snapshot.items.first { $0.title == title }
    }

    static func historyItem(_ id: PlanItemID, in snapshot: PlanningSnapshot) -> PlanItem? {
        snapshot.history.first { $0.id == id }
    }

    /// Vorkommen eines Serientermins.
    static func occurrence(_ key: AppleItemKey, at date: Date) -> AppleItemKey {
        var occurrence = key
        occurrence.occurrenceDate = date
        return occurrence
    }
}

/// Führt `body` aus und liefert den geworfenen `MaatError` (`nil` bei Erfolg).
func wp0008Error(_ body: () async throws -> Void) async -> MaatError? {
    do {
        try await body()
        return nil
    } catch let error as MaatError {
        return error
    } catch {
        Issue.record("Erwartet war ein MaatError, geworfen wurde: \(error)")
        return nil
    }
}

extension MaatError {
    var wp0008IsInvalidInput: Bool {
        if case .invalidInput = self { return true }
        return false
    }

    var wp0008IsSaveFailed: Bool {
        if case .saveFailed = self { return true }
        return false
    }

    var wp0008IsPersistence: Bool {
        if case .persistence = self { return true }
        return false
    }

    var wp0008IsNotFound: Bool {
        if case .notFound = self { return true }
        return false
    }

    var wp0008IsAmbiguous: Bool {
        if case .ambiguous = self { return true }
        return false
    }

    var wp0008IsUnavailable: Bool {
        if case .unavailable = self { return true }
        return false
    }

    var wp0008IsNotImplemented: Bool {
        if case .notImplemented = self { return true }
        return false
    }
}

extension PlanItemID {
    var wp0008RecordID: MaatID? {
        if case .record(let id) = self { return id }
        return nil
    }
}

extension LinkState {
    var wp0008IsDeleted: Bool {
        if case .deleted = self { return true }
        return false
    }

    var wp0008IsAmbiguous: Bool {
        if case .ambiguous = self { return true }
        return false
    }
}
