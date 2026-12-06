import Foundation
import Testing
import MaatCore
import MaatFakes

// Hilfen der Tests von v1/WP_0006 (Umplanung). Nur synthetische Daten, nur In-Memory-Ports.

/// Feste Zeitpunkte in Europe/Zurich.
enum WP0006Time {
    static let calendar = TestClock.zurich

    /// 2026-12-01 00:00 Europe/Zurich (MEZ, UTC+1). Zwischen 2026-10-25 und 2027-03-28 gibt es
    /// keinen Wechsel der Sommerzeit; `dec` rechnet deshalb in festen Sekunden.
    static let decemberFirst: TimeInterval = 1_796_079_600

    /// Lokale Zeit im Dezember 2026; Tag 7 ist Montag, Tag 8 Dienstag. Tage unter 1 liegen im November.
    static func dec(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Date(timeIntervalSince1970: decemberFirst + TimeInterval((day - 1) * 86_400 + hour * 3_600 + minute * 60))
    }

    /// 2027-03-28 00:00 Europe/Zurich (MEZ); an diesem Tag springt die Uhr um 02:00 auf 03:00.
    static let dstDayMidnight = Date(timeIntervalSince1970: 1_806_188_400)
    /// 2027-03-28 07:00 Europe/Zurich (MESZ, UTC+2).
    static let dstDaySeven = Date(timeIntervalSince1970: 1_806_210_000)
    /// 2027-03-28 22:00 Europe/Zurich (MESZ).
    static let dstDayTwentyTwo = Date(timeIntervalSince1970: 1_806_264_000)

    static func minutes(_ value: Int) -> TimeInterval {
        TimeInterval(value * 60)
    }

    static func span(_ start: Date, _ end: Date) -> DateInterval {
        DateInterval(start: start, end: end)
    }

    /// Lokale Minuten seit Mitternacht (Wanduhr).
    static func localMinuteOfDay(_ date: Date) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? -1) * 60 + (parts.minute ?? -1)
    }

    static func localSecond(_ date: Date) -> Int {
        calendar.component(.second, from: date)
    }

    static func sameLocalDay(_ lhs: Date, _ rhs: Date) -> Bool {
        calendar.isDate(lhs, inSameDayAs: rhs)
    }
}

/// Kalender, Einträge und Planungsstände von Hand (PlanningEngine ist in diesem Worktree ein Stub).
enum WP0006World {
    static let planCalendar = AppleCalendar(
        id: "wp6-planung", sourceID: "wp6-lokal", sourceTitle: "Lokal", entity: .event,
        title: "Planung", allowsModifications: true
    )
    /// Fixer Kalender: steht in `fixedCalendarIDs`, ist aber beschreibbar.
    static let fixedCalendar = AppleCalendar(
        id: "wp6-stundenplan", sourceID: "wp6-lokal", sourceTitle: "Lokal", entity: .event,
        title: "Stundenplan", allowsModifications: true
    )
    /// Schreibgeschützter Kalender (abonniert); nicht in `fixedCalendarIDs`.
    static let readOnlyCalendar = AppleCalendar(
        id: "wp6-abo", sourceID: "wp6-abos", sourceTitle: "Abonnements", entity: .event,
        title: "Abo", allowsModifications: false
    )
    static let taskList = AppleCalendar(
        id: "wp6-aufgaben", sourceID: "wp6-lokal", sourceTitle: "Lokal", entity: .reminder,
        title: "Aufgaben", allowsModifications: true
    )

    static let allCalendars = [planCalendar, fixedCalendar, readOnlyCalendar, taskList]

    static func eventKey(_ name: String, calendar: AppleCalendar) -> AppleItemKey {
        AppleItemKey(
            entity: .event, localID: "wp6-\(name)", externalID: "wp6-x-\(name)",
            calendarID: calendar.id, sourceID: calendar.sourceID
        )
    }

    static func reminderKey(_ name: String) -> AppleItemKey {
        AppleItemKey(
            entity: .reminder, localID: "wp6-\(name)", externalID: "wp6-x-\(name)",
            calendarID: taskList.id, sourceID: taskList.sourceID
        )
    }

    /// Zeitgebundener Termin (oder ganztägig mit `allDay`).
    static func event(
        _ name: String,
        _ title: String,
        _ start: Date,
        _ end: Date,
        calendar: AppleCalendar = planCalendar,
        allDay: Bool = false,
        workBlock: Bool = false
    ) -> PlanItem {
        let key = eventKey(name, calendar: calendar)
        let event = MaatCore.AppleEvent(
            key: key, title: title, start: start, end: end, isAllDay: allDay,
            notes: nil, isDetached: false, hasAlarms: false
        )
        return PlanItem(
            id: .apple(key), entity: .event, title: title, event: event,
            linkState: .linked, calendarID: calendar.id, isReadOnly: !calendar.allowsModifications,
            areaIDs: [], isWorkBlock: workBlock, isDeadline: false,
            children: [], checklist: [], blocks: [], deadlineMembers: [], blockers: [],
            earmarks: [], bookedSeconds: 0
        )
    }

    /// Offene Aufgabe (Erinnerung), optional mit Fälligkeit mit Uhrzeit.
    static func task(_ name: String, _ title: String, due: Date? = nil, isDeadline: Bool = false) -> PlanItem {
        let key = reminderKey(name)
        let reminder = AppleReminder(
            key: key, title: title, due: due.map { DueDate(date: $0, hasTime: true) }, priority: 0,
            isCompleted: false, hasAlarms: false
        )
        return PlanItem(
            id: .apple(key), entity: .reminder, title: title, reminder: reminder,
            linkState: .linked, calendarID: taskList.id, isReadOnly: false,
            areaIDs: [], isWorkBlock: false, isDeadline: isDeadline,
            children: [], checklist: [], blocks: [], deadlineMembers: [], blockers: [],
            kanban: .open, earmarks: [], bookedSeconds: 0
        )
    }

    static func snapshot(generatedAt: Date, items: [PlanItem]) -> PlanningSnapshot {
        PlanningSnapshot(
            generatedAt: generatedAt,
            window: DateInterval(start: WP0006Time.dec(-30, 0), end: WP0006Time.dec(60, 0)),
            access: [.event: .fullAccess, .reminder: .fullAccess],
            calendars: allCalendars,
            fixedCalendarIDs: [fixedCalendar.id],
            areas: [],
            areaSources: [],
            items: items,
            history: [],
            issues: []
        )
    }

    /// Standard: «jetzt» ist Montag, 7. Dezember 2026, 06:00.
    static let defaultNow = WP0006Time.dec(7, 6)

    static func plan(
        _ moves: [BlockMove],
        items: [PlanItem],
        generatedAt: Date = defaultNow,
        settings: PlanningSettings = .standard,
        ids: any IDGenerating = SequentialIDGenerator()
    ) -> ReschedulePlan {
        RescheduleEngine.plan(
            MoveRequest(moves: moves),
            in: snapshot(generatedAt: generatedAt, items: items),
            settings: settings,
            calendar: WP0006Time.calendar,
            ids: ids
        )
    }

    /// Alle Vorschläge zu einem Eintrag.
    static func changes(for item: PlanItem, in plan: ReschedulePlan) -> [ProposedMove] {
        plan.changes.filter { $0.item == item.id }
    }

    static func overlapConflicts(_ plan: ReschedulePlan) -> [Conflict] {
        plan.conflicts.filter {
            if case .overlap = $0 { return true }
            return false
        }
    }

    static func hasNoSlot(_ plan: ReschedulePlan, title: String) -> Bool {
        plan.conflicts.contains(.noSlot(title: title))
    }

    static func hasDeadlineConflict(_ plan: ReschedulePlan, due: Date) -> Bool {
        plan.conflicts.contains {
            if case .deadline(_, let conflictDue) = $0 { return conflictDue == due }
            return false
        }
    }

    static func hasAnyDeadlineConflict(_ plan: ReschedulePlan) -> Bool {
        plan.conflicts.contains {
            if case .deadline = $0 { return true }
            return false
        }
    }

    static func hasAnyDependencyConflict(_ plan: ReschedulePlan) -> Bool {
        plan.conflicts.contains {
            if case .dependency = $0 { return true }
            return false
        }
    }

    static func afterDeadlineDues(_ move: ProposedMove) -> [Date] {
        move.warnings.compactMap {
            if case .afterDeadline(_, let due) = $0 { return due }
            return nil
        }
    }

    static func hasBeforePrerequisite(_ move: ProposedMove) -> Bool {
        move.warnings.contains {
            if case .beforePrerequisite = $0 { return true }
            return false
        }
    }

    static func overlaps(_ lhs: DateInterval, _ rhs: DateInterval) -> Bool {
        lhs.start < rhs.end && rhs.start < lhs.end
    }
}

/// ID-Generator, der jede ausgegebene ID festhält.
final class WP0006RecordingIDs: IDGenerating, @unchecked Sendable {
    private let lock = NSLock()
    private let inner = SequentialIDGenerator()
    private var issued: [MaatID] = []

    init() {}

    func next() -> MaatID {
        let id = inner.next()
        lock.withLock { issued.append(id) }
        return id
    }

    func all() -> [MaatID] {
        lock.withLock { issued }
    }
}

/// Ein `updateEvent`-Aufruf, wie er beim Port ankam.
struct WP0006UpdateCall: Sendable, Equatable {
    var key: AppleItemKey
    var patch: EventPatch
    var span: SeriesSpan
}

/// Port-Spion: reicht alles an die In-Memory-Welt durch und hält schreibende Aufrufe fest.
actor WP0006SpyPort: AppleDataPort {
    let inner: InMemoryAppleData
    private var updateCalls: [WP0006UpdateCall] = []
    private var otherWriteCalls = 0

    init(inner: InMemoryAppleData) {
        self.inner = inner
    }

    func updates() -> [WP0006UpdateCall] {
        updateCalls
    }

    /// Schreibende Aufrufe ausser `updateEvent` (create, delete, Erinnerungen).
    func otherWrites() -> Int {
        otherWriteCalls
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
        otherWriteCalls += 1
        return try await inner.createEvent(draft)
    }

    func updateEvent(_ key: AppleItemKey, patch: EventPatch, span: SeriesSpan) async throws -> MaatCore.AppleEvent {
        updateCalls.append(WP0006UpdateCall(key: key, patch: patch, span: span))
        return try await inner.updateEvent(key, patch: patch, span: span)
    }

    func deleteEvent(_ key: AppleItemKey, span: SeriesSpan) async throws {
        otherWriteCalls += 1
        try await inner.deleteEvent(key, span: span)
    }

    func createReminder(_ draft: ReminderDraft) async throws -> AppleReminder {
        otherWriteCalls += 1
        return try await inner.createReminder(draft)
    }

    func updateReminder(_ key: AppleItemKey, patch: ReminderPatch) async throws -> AppleReminder {
        otherWriteCalls += 1
        return try await inner.updateReminder(key, patch: patch)
    }

    func deleteReminder(_ key: AppleItemKey) async throws {
        otherWriteCalls += 1
        try await inner.deleteReminder(key)
    }

    func changes() async -> AsyncStream<Void> {
        await inner.changes()
    }
}

/// Double für `PlanningReading`: baut bei jedem Aufruf einen Stand aus dem aktuellen Bestand der
/// In-Memory-Welt (je Vorkommen ein Eintrag mit `PlanItemID.apple(key)`).
struct WP0006LiveReading: PlanningReading {
    let apple: InMemoryAppleData
    let clock: any MaatClock
    let window: DateInterval
    let fixedCalendarIDs: Set<String>

    func snapshot() async -> PlanningSnapshot {
        let calendars = WP0006World.allCalendars
        let events = (try? await apple.events(in: window, calendarIDs: nil)) ?? []
        let items = events.map { event in
            let calendar = calendars.first { $0.id == event.key.calendarID }
            return PlanItem(
                id: .apple(event.key), entity: .event, title: event.title, event: event,
                linkState: .linked, calendarID: event.key.calendarID,
                isReadOnly: !(calendar?.allowsModifications ?? true),
                areaIDs: [], isWorkBlock: false, isDeadline: false,
                children: [], checklist: [], blocks: [], deadlineMembers: [], blockers: [],
                earmarks: [], bookedSeconds: 0
            )
        }
        return PlanningSnapshot(
            generatedAt: clock.now(),
            window: window,
            access: [.event: .fullAccess, .reminder: .fullAccess],
            calendars: calendars,
            fixedCalendarIDs: fixedCalendarIDs,
            areas: [],
            areaSources: [],
            items: items,
            history: [],
            issues: []
        )
    }

    func refresh() async throws -> PlanningSnapshot {
        await snapshot()
    }

    func setWindow(_ interval: DateInterval) async throws -> PlanningSnapshot {
        await snapshot()
    }

    func updates() async -> AsyncStream<PlanningSnapshot> {
        let (stream, continuation) = AsyncStream<PlanningSnapshot>.makeStream()
        continuation.finish()
        return stream
    }

    func requestAccess(_ entity: AppleEntity) async throws -> AccessState {
        try await apple.requestAccess(for: entity)
    }
}

/// Eine In-Memory-Welt mit Spion, lebendem Planungsstand und `RescheduleService`.
struct WP0006ServiceWorld {
    let clock: TestClock
    let apple: InMemoryAppleData
    let spy: WP0006SpyPort
    let service: RescheduleService

    /// «Jetzt» ist Montag, 7. Dezember 2026, 08:00.
    init(now: Date = WP0006Time.dec(7, 8)) async {
        clock = TestClock(now)
        apple = InMemoryAppleData(clock: clock)
        for calendar in WP0006World.allCalendars {
            await apple.addCalendar(calendar)
        }
        await apple.setDefaultCalendar(WP0006World.planCalendar.id, for: .event)
        spy = WP0006SpyPort(inner: apple)
        let reading = WP0006LiveReading(
            apple: apple,
            clock: clock,
            window: DateInterval(start: WP0006Time.dec(-30, 0), end: WP0006Time.dec(60, 0)),
            fixedCalendarIDs: [WP0006World.fixedCalendar.id]
        )
        service = RescheduleService(
            reading: reading, apple: spy, settings: .standard, clock: clock, ids: SequentialIDGenerator()
        )
    }

    /// Legt einen Termin «von aussen» an (zählt nicht als Portschreibzugriff).
    func add(
        _ title: String,
        _ start: Date,
        _ end: Date,
        calendar: AppleCalendar = WP0006World.planCalendar,
        location: String? = nil,
        notes: String? = nil,
        recurrence: RecurrenceRule? = nil
    ) async -> MaatCore.AppleEvent {
        await apple.externalCreateEvent(
            EventDraft(
                calendarID: calendar.id, title: title, start: start, end: end, isAllDay: false,
                location: location, notes: notes, recurrence: recurrence
            )
        )
    }

    /// Der gespeicherte Einzeltermin mit dieser lokalen Kennung.
    func stored(_ event: MaatCore.AppleEvent) async -> MaatCore.AppleEvent? {
        await apple.storedEvents().first { $0.key.localID == event.key.localID && $0.key.occurrenceDate == nil }
    }

    /// Ein Vorschlag von Hand, mit `old` gleich dem aktuellen Intervall des Termins.
    static func proposal(
        _ id: MaatID,
        _ event: MaatCore.AppleEvent,
        to start: Date,
        _ end: Date,
        cause: MoveCause = .requested
    ) -> ProposedMove {
        ProposedMove(
            id: id, item: .apple(event.key), title: event.title,
            old: DateInterval(start: event.start, end: event.end),
            new: DateInterval(start: start, end: end),
            cause: cause, warnings: []
        )
    }

    static func handPlan(_ changes: [ProposedMove]) -> ReschedulePlan {
        ReschedulePlan(
            request: MoveRequest(moves: changes.filter { $0.cause == .requested }.map {
                BlockMove(item: $0.item, newStart: $0.new.start, newEnd: $0.new.end)
            }),
            changes: changes,
            conflicts: []
        )
    }

    /// Erwarteter Patch: nur Beginn und Ende gesetzt.
    static func startEndPatch(_ interval: DateInterval) -> EventPatch {
        var patch = EventPatch()
        patch.start = .set(interval.start)
        patch.end = .set(interval.end)
        return patch
    }

    static func isStale(_ error: MaatError?) -> Bool {
        if case .stale = error { return true }
        return false
    }

    static func isSaveFailed(_ error: MaatError?) -> Bool {
        if case .saveFailed = error { return true }
        return false
    }
}
