import Foundation
import Testing
import MaatCore
import MaatFakes

/// Zu testendes Verhalten 21: `DemoWorld.seed()`.
@Suite("WP_0002 DemoWorld", .timeLimit(.minutes(1)))
struct WP0002DemoWorldTests {

    /// Mittwoch, 9. Dezember 2026, 10:00, und Freitag, 12. Februar 2027, 15:00 (Zürich).
    static let seedDates: [Date] = [WP0002Time.date(2026, 12, 9, 10), WP0002Time.date(2027, 2, 12, 15)]

    private static var recordTypes: [any MaatRecord.Type] {
        [
            Area.self, AreaSource.self, ItemRecord.self, AreaAssignment.self, BlockTask.self, DeadlineLink.self,
            Dependency.self, Earmark.self, Estimate.self, RecurringSeries.self, CalendarSetting.self, WorkSession.self,
            SessionEvent.self, ModelAccessPolicy.self, Proposal.self, Conversation.self, ChatMessage.self,
            ProviderConfig.self, AppSetting.self,
        ]
    }

    /// Vergleicht die Datensätze einer Art in zwei Speichern als Werte (nicht als Bytes), nach ID sortiert.
    private static func sameRecords<R: MaatRecord>(
        _ type: R.Type, _ first: InMemoryMaatStore, _ second: InMemoryMaatStore
    ) async throws -> (equal: Bool, count: Int) {
        let a = try await first.all(type).sorted { $0.id.raw.uuidString < $1.id.raw.uuidString }
        let b = try await second.all(type).sorted { $0.id.raw.uuidString < $1.id.raw.uuidString }
        return (a == b, a.count)
    }

    private static func eventOrder(_ lhs: MaatCore.AppleEvent, _ rhs: MaatCore.AppleEvent) -> Bool {
        let l = (lhs.key.localID, lhs.key.occurrenceDate ?? .distantPast, lhs.start, lhs.title)
        let r = (rhs.key.localID, rhs.key.occurrenceDate ?? .distantPast, rhs.start, rhs.title)
        return l < r
    }

    private static func reminderOrder(_ lhs: AppleReminder, _ rhs: AppleReminder) -> Bool {
        (lhs.key.localID, lhs.title) < (rhs.key.localID, rhs.title)
    }

    private static func resolves(_ ref: AppleItemKey, in apple: InMemoryAppleData) async throws -> Bool {
        switch ref.entity {
        case .event: return try await apple.event(for: ref) != nil
        case .reminder: return try await apple.reminder(for: ref) != nil
        }
    }

    @Test("init erzeugt leere Ports")
    func initIsEmpty() async throws {
        let world = DemoWorld(clock: TestClock(Self.seedDates[0]), ids: SequentialIDGenerator())
        #expect(try await world.apple.calendars(for: .event).isEmpty)
        #expect(try await world.apple.calendars(for: .reminder).isEmpty)
        #expect(await world.apple.storedEvents().isEmpty)
        #expect(await world.apple.storedReminders().isEmpty)
        #expect(try await world.store.all(Area.self).isEmpty)
        #expect(try await world.store.journal(after: 0).isEmpty)
        #expect(await world.credentials.accounts().isEmpty)
    }

    @Test("seed enthält jede verlangte Kategorie relativ zum heutigen Tag der Uhr", arguments: seedDates)
    func seedContainsAllCategories(_ now: Date) async throws {
        let clock = TestClock(now)
        let world = DemoWorld(clock: clock, ids: SequentialIDGenerator())
        try await world.seed()
        let apple = world.apple
        let store = world.store
        let calendar = clock.calendar
        let today = DayKey(now, calendar: calendar)
        let todayInterval = today.interval(in: calendar)
        let week = try #require(calendar.dateInterval(of: .weekOfYear, for: now))

        // Kalender und Listen
        let eventCalendars = try await apple.calendars(for: .event)
        let lists = try await apple.calendars(for: .reminder)
        let settings = try await store.all(CalendarSetting.self)
        let fixedIDs = Set(settings.filter(\.isFixed).map(\.calendarID))
        #expect(eventCalendars.count == 2, "zwei Kalender")
        #expect(eventCalendars.contains { fixedIDs.contains($0.id) }, "ein Kalender als fix markiert")
        #expect(eventCalendars.contains { !$0.allowsModifications }, "ein Kalender schreibgeschützt")
        #expect(lists.count == 3, "drei Listen")
        #expect(Set(lists.map(\.sourceID)).count == 2, "Listen aus zwei Quellen")

        // Bereiche
        let areas = try await store.all(Area.self)
        let sources = try await store.all(AreaSource.self)
        let assignments = try await store.all(AreaAssignment.self)
        let items = try await store.all(ItemRecord.self)
        #expect(areas.count == 3, "drei Bereiche")
        #expect(areas.contains { area in
            guard let list = area.targetListID, let target = area.targetCalendarID else { return false }
            return lists.contains { $0.id == list } && eventCalendars.contains { $0.id == target }
        }, "ein Bereich mit Zielliste und Zielkalender")
        #expect(!sources.isEmpty, "Quellenzuordnungen")
        #expect(!assignments.isEmpty, "Einzelzuordnungen")

        let allReminders = try await apple.reminders(WP0002Fixture.allReminders)
        let open = allReminders.filter { !$0.isCompleted }
        var taskInTwoAreas = false
        for reminder in allReminders {
            let recordIDs = Set(items.filter { $0.ref.entity == .reminder && $0.ref.localID == reminder.key.localID }.map(\.id))
            let viaSource = sources.filter { $0.entity == .reminder && $0.calendarID == reminder.key.calendarID }.map(\.areaID)
            let viaAssignment = assignments.filter { recordIDs.contains($0.itemID) }.map(\.areaID)
            if Set(viaSource).union(viaAssignment).count >= 2 { taskInTwoAreas = true }
        }
        #expect(taskInTwoAreas, "eine Aufgabe in zwei Bereichen")

        // Termine
        let weekEvents = try await apple.events(in: week, calendarIDs: nil)
        let todayEvents = try await apple.events(in: todayInterval, calendarIDs: nil)
        #expect(!todayEvents.isEmpty, "Termine heute")
        #expect(weekEvents.contains { !todayInterval.contains($0.start) }, "Termine an anderen Tagen dieser Woche")
        #expect(weekEvents.contains { $0.isAllDay }, "ein ganztägiger Termin")
        #expect(await apple.storedEvents().contains { $0.recurrence != nil }, "ein Serientermin")
        let timed = weekEvents.filter { !$0.isAllDay }
        var overlapping = false
        for (index, first) in timed.enumerated() {
            for second in timed.dropFirst(index + 1) where first.start < second.end && second.start < first.end {
                overlapping = true
            }
        }
        #expect(overlapping, "zwei sich überschneidende Termine")

        // Arbeitsblock mit Checkliste aus drei Aufgaben
        let blockTasks = try await store.all(BlockTask.self)
        var blockFound = false
        for block in items where block.isWorkBlock && block.ref.entity == .event {
            let tasks = blockTasks.filter { $0.blockItemID == block.id }
            guard tasks.count == 3, let event = try await apple.event(for: block.ref) else { continue }
            let taskRecords = tasks.compactMap { task in items.first { $0.id == task.taskItemID } }
            if week.contains(event.start), taskRecords.count == 3, taskRecords.allSatisfy({ $0.ref.entity == .reminder }) {
                blockFound = true
            }
        }
        #expect(blockFound, "Arbeitsblock dieser Woche mit Checkliste aus drei Aufgaben")

        // Aufgaben
        #expect(open.contains { $0.due.map { todayInterval.contains($0.date) } == true }, "fällig heute")
        #expect(open.contains { $0.due.map { $0.date < todayInterval.start } == true }, "überfällig")
        let earmarks = try await store.all(Earmark.self)
        #expect(earmarks.contains { mark in mark.day == today && items.contains { $0.id == mark.itemID } }, "vorgemerkt für heute")
        #expect(allReminders.contains { $0.isCompleted }, "erledigt")

        var parentWithMixedChildren = false
        for parentID in Set(items.compactMap(\.parentID)) {
            var states: [Bool] = []
            for child in items where child.parentID == parentID && child.ref.entity == .reminder {
                if let reminder = try await apple.reminder(for: child.ref) { states.append(reminder.isCompleted) }
            }
            if states.count >= 2, states.contains(true), states.contains(false) { parentWithMixedChildren = true }
        }
        #expect(parentWithMixedChildren, "Aufgabe mit Unteraufgaben, eine erledigt")

        var openPrerequisite = false
        for dependency in try await store.all(Dependency.self) {
            guard let prerequisite = items.first(where: { $0.id == dependency.prerequisiteItemID }),
                  prerequisite.ref.entity == .reminder,
                  let reminder = try await apple.reminder(for: prerequisite.ref) else { continue }
            if !reminder.isCompleted && items.contains(where: { $0.id == dependency.blockedItemID }) { openPrerequisite = true }
        }
        #expect(openPrerequisite, "Aufgabe mit offener Voraussetzung")

        let estimates = try await store.all(Estimate.self)
        #expect(estimates.contains { estimate in items.contains { $0.id == estimate.itemID } }, "Aufgabe mit Schätzung")

        // Fristen
        let links = try await store.all(DeadlineLink.self)
        let deadlines = items.filter(\.isDeadline)
        #expect(deadlines.contains { deadline in links.filter { $0.deadlineItemID == deadline.id }.count >= 2 },
                "gemeinsame Frist mit zwei Aufgaben")
        #expect(deadlines.contains { $0.ref.entity == .event }, "Kalendertermin als Frist")

        // Wiederkehrende Aufgaben
        let series = try await store.all(RecurringSeries.self)
        #expect(series.contains { if case .calendar = $0.recurrence { true } else { false } }, "wiederkehrend nach Kalender")
        #expect(series.contains { if case .afterCompletion = $0.recurrence { true } else { false } }, "wiederkehrend ab Erledigung")

        // Sitzungen
        let sessions = try await store.all(WorkSession.self)
        let sessionEvents = try await store.all(SessionEvent.self)
        #expect(!sessions.isEmpty, "eine abgeschlossene Sitzung")
        for session in sessions {
            let ordered = sessionEvents.filter { $0.sessionID == session.id }.sorted { $0.at < $1.at }
            #expect(ordered.last?.kind == .stop, "keine laufende Sitzung")
        }
        #expect(sessions.contains { session in
            let own = sessionEvents.filter { $0.sessionID == session.id }
            return own.contains { $0.kind == .pause } && Set(own.compactMap(\.taskItemID)).count >= 2
        }, "Sitzung mit zwei Aufgaben und Pause")

        // Vorschlag und Gespräch
        let proposals = try await store.all(Proposal.self)
        #expect(proposals.contains { proposal in
            guard proposal.status == .pending, case .mcp = proposal.origin, proposal.actions.count == 1 else { return false }
            if case .createTask = proposal.actions[0].payload { return true }
            return false
        }, "ausstehender MCP-Vorschlag mit einer neuen Aufgabe")
        #expect(!(try await store.all(Conversation.self)).isEmpty, "ein gespeichertes Gespräch")

        // Keine Anbieter, keine Geheimnisse
        #expect(try await store.all(ProviderConfig.self).isEmpty, "keine Anbieterkonfiguration")
        #expect(await world.credentials.accounts().isEmpty, "kein Schlüsselspeicher-Eintrag")

        // Verknüpfte Datensätze zeigen auf vorhandene Apple-Einträge.
        for item in items where item.state == .linked {
            #expect(try await Self.resolves(item.ref, in: apple), "verknüpfter Datensatz ohne Apple-Eintrag")
        }
    }

    @Test("Gleiche Uhr und gleicher ID-Generator ergeben denselben Bestand")
    func seedIsDeterministic() async throws {
        let now = Self.seedDates[0]
        let first = DemoWorld(clock: TestClock(now), ids: SequentialIDGenerator())
        let second = DemoWorld(clock: TestClock(now), ids: SequentialIDGenerator())
        try await first.seed()
        try await second.seed()

        for entity in AppleEntity.allCases {
            let a = try await first.apple.calendars(for: entity).sorted { $0.id < $1.id }
            let b = try await second.apple.calendars(for: entity).sorted { $0.id < $1.id }
            #expect(a == b)
        }
        let eventsA = await first.apple.storedEvents().sorted(by: Self.eventOrder)
        let eventsB = await second.apple.storedEvents().sorted(by: Self.eventOrder)
        #expect(!eventsA.isEmpty)
        #expect(eventsA == eventsB)
        let remindersA = await first.apple.storedReminders().sorted(by: Self.reminderOrder)
        let remindersB = await second.apple.storedReminders().sorted(by: Self.reminderOrder)
        #expect(!remindersA.isEmpty)
        #expect(remindersA == remindersB)

        var recordCount = 0
        for type in Self.recordTypes {
            let result = try await Self.sameRecords(type, first.store, second.store)
            #expect(result.equal, "Datensätze \(type) verschieden")
            recordCount += result.count
        }
        #expect(recordCount > 0)
        #expect(await first.credentials.accounts().isEmpty)
        #expect(await second.credentials.accounts().isEmpty)
    }
}
