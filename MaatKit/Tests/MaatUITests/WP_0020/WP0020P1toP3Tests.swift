import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

/// Alle Karten eines Bretts, Spalte für Spalte.
func wp0020Cards(_ board: KanbanBoard) -> [PlanItem] {
    board.open + board.inProgress + board.blocked + board.done
}

@Suite("WP_0020 Szenarien P1–P3")
@MainActor
struct WP0020P1toP3Tests {
    // P1: Ein vorhandener Termin erscheint nach Zugriff im Tages- und Wochenmodell am richtigen Tag;
    // eine Aufgabe wird über `setDeadline` mit genau diesem Eintrag verbunden; kein zweiter Termin,
    // keine neue Erinnerung.
    @Test("P1 Vorhandener Apple-Bestand", .timeLimit(.minutes(1)))
    func p1ExistingAppleData() async throws {
        let start = try WP0020Time.at(2026, 12, 11, 10, 0)
        let world = try await WP0020World.make { apple in
            _ = await apple.externalCreateEvent(EventDraft(
                calendarID: WP0020World.studyCalendar.id,
                title: "Projektabgabe",
                start: start,
                end: start.addingTimeInterval(3600),
                isAllDay: false
            ))
            for entity in AppleEntity.allCases {
                await apple.setAccess(.notDetermined, for: entity)
                await apple.setAccessAfterRequest(.fullAccess, for: entity)
            }
        }
        await world.expectNoModel()
        let originalKey = try #require(await world.storedEvents(titled: "Projektabgabe").first?.key)

        // Zugriff über die Oberfläche (Heute), danach laden.
        let today = TodayModel(environment: world.environment, navigation: world.navigation)
        await today.requestAccess(.event)
        await today.requestAccess(.reminder)
        let snapshot = try await world.load()
        #expect(snapshot.access[.event] == .fullAccess)

        let friday = DayKey(year: 2026, month: 12, day: 11)
        world.navigation.focusDay = friday
        today.apply(snapshot)
        #expect(today.plan.timed.filter { $0.title == "Projektabgabe" }.count == 1)

        let week = WeekModel(environment: world.environment, navigation: world.navigation)
        week.apply(snapshot)
        #expect(week.week.days.count == 7)
        for day in week.week.days {
            let count = day.timed.filter { $0.title == "Projektabgabe" }.count
            #expect(count == (day.day == friday ? 1 : 0), "Tag \(day.day)")
        }

        // Aufgabe mit genau diesem Eintrag verbinden.
        let taskID = try await world.task("Abgabe vorbereiten", list: WP0020World.studyList.id)
        let withTask = try await world.load()
        let event = try #require(WP0020World.items(titled: "Projektabgabe", in: withTask).first)
        try await world.environment.writing.setDeadline(task: taskID, deadline: event.id)
        let linked = try await world.load()

        let task = try WP0020World.item(taskID, in: linked)
        let deadlineID = try #require(task.deadline)
        let deadline = try WP0020World.item(deadlineID, in: linked)
        #expect(deadline.title == "Projektabgabe")
        #expect(deadline.entity == .event)
        #expect(deadline.event?.key.localID == originalKey.localID)
        #expect(WP0020World.items(titled: "Projektabgabe", in: linked).count == 1)

        // Weiterhin genau ein solcher Termin, keine neue Erinnerung.
        #expect(await world.storedEvents(titled: "Projektabgabe").count == 1)
        #expect(await world.apple.storedEvents().count == 1)
        #expect(await world.apple.storedReminders().map(\.title) == ["Abgabe vorbereiten"])

        week.apply(linked)
        let fridayPlan = try #require(week.week.days.first { $0.day == friday })
        #expect(fridayPlan.timed.filter { $0.title == "Projektabgabe" }.count == 1)
    }

    // P2: Aufgabe mit manueller Bereichszuordnung und 35 gebuchten Minuten wird von aussen umbenannt
    // und in eine andere Liste verschoben (neue lokale Kennung). Dieselbe Karte zeigt neuen Titel,
    // Zuordnung und 35 Minuten. Eine Änderung in maat steht im Apple-Bestand. Nach Neustart bleiben
    // Zuordnung und Zeit.
    @Test("P2 Apple-Änderung und Neustart", .timeLimit(.minutes(1)))
    func p2AppleChangeAndRestart() async throws {
        let world = try await WP0020World.make()
        await world.expectNoModel()
        let area = try await world.makeArea("Seminar")
        let taskID = try await world.task("Zusammenfassung", list: WP0020World.studyList.id)
        try await world.environment.writing.setAssignment(taskID, areaID: area.id, assigned: true)
        try await world.book(taskID, minutes: 35)
        let before = try WP0020World.item(taskID, in: try await world.load())
        let oldKey = try #require(before.reminder?.key)
        let recordID = try #require(before.record?.id)

        var outside = ReminderPatch()
        outside.title = .set("Zusammenfassung Kapitel 3")
        outside.calendarID = .set(WP0020World.homeList.id)
        await world.apple.externalUpdateReminder(oldKey, outside)
        let moved = try #require(await world.storedReminders(titled: "Zusammenfassung Kapitel 3").first)
        #expect(moved.key.localID != oldKey.localID)

        let snapshot = try await world.load()
        let card = try WP0020World.item(taskID, in: snapshot)
        #expect(card.title == "Zusammenfassung Kapitel 3")
        #expect(card.calendarID == WP0020World.homeList.id)
        #expect(card.areaIDs.contains(area.id))
        #expect(card.bookedSeconds == 35 * 60)
        #expect(card.record?.id == recordID)
        #expect(WP0020World.items(titled: "Zusammenfassung Kapitel 3", in: snapshot).count == 1)
        #expect(WP0020World.items(titled: "Zusammenfassung", in: snapshot).isEmpty)

        let kanban = KanbanModel(environment: world.environment, navigation: world.navigation)
        kanban.apply(snapshot)
        kanban.select([area.id])
        let cards = wp0020Cards(kanban.board).filter { $0.id == taskID }
        #expect(cards.count == 1)
        #expect(cards.first?.title == "Zusammenfassung Kapitel 3")

        // Änderung in maat erscheint im Apple-Bestand.
        var patch = TaskPatch()
        patch.title = .set("Zusammenfassung Kapitel 3 fertig")
        try await world.environment.writing.updateTask(taskID, patch)
        let written = await world.storedReminders(titled: "Zusammenfassung Kapitel 3 fertig")
        #expect(written.count == 1)
        #expect(written.first?.key.calendarID == WP0020World.homeList.id)
        #expect(await world.apple.storedReminders().count == 1)

        // Neustart über demselben Speicher und Apple-Bestand.
        let again = world.restarted()
        await again.expectNoModel()
        let afterRestart = try await again.load()
        let restartedCard = try WP0020World.item(taskID, in: afterRestart)
        #expect(restartedCard.title == "Zusammenfassung Kapitel 3 fertig")
        #expect(restartedCard.areaIDs.contains(area.id))
        #expect(restartedCard.bookedSeconds == 35 * 60)
        let report = try await again.environment.time.report(TimeQuery())
        #expect(report.perTask[recordID] == 35 * 60)
    }

    // P3: Dieselbe Aufgabe in zwei Bereichen erscheint in beiden und in der kombinierten Auswertung
    // (Anzahl, Zeit) einmal. Nach Löschung von aussen fehlt sie im aktiven Plan; 35 Minuten stehen
    // im Verlauf des Bereichs und im Zeitbericht.
    @Test("P3 Mehrfachzuordnung und Löschung", .timeLimit(.minutes(1)))
    func p3MultipleAreasAndDeletion() async throws {
        let world = try await WP0020World.make()
        await world.expectNoModel()
        let math = try await world.makeArea("Mathematik", sortIndex: 0)
        let physics = try await world.makeArea("Physik", sortIndex: 1)
        let taskID = try await world.task("Übungsblatt 5", list: WP0020World.studyList.id)
        try await world.environment.writing.setAssignment(taskID, areaID: math.id, assigned: true)
        try await world.environment.writing.setAssignment(taskID, areaID: physics.id, assigned: true)
        try await world.book(taskID, minutes: 35)
        let snapshot = try await world.load()
        let item = try WP0020World.item(taskID, in: snapshot)
        let key = try #require(item.reminder?.key)
        let recordID = try #require(item.record?.id)

        let kanban = KanbanModel(environment: world.environment, navigation: world.navigation)
        kanban.apply(snapshot)
        for area in [math, physics] {
            kanban.select([area.id])
            #expect(wp0020Cards(kanban.board).filter { $0.id == taskID }.count == 1, "Bereich \(area.name)")
        }
        kanban.select([math.id, physics.id])
        #expect(wp0020Cards(kanban.board).filter { $0.id == taskID }.count == 1)
        let combined = try #require(kanban.summary)
        #expect(combined.openTaskCount == 1)
        #expect(combined.tasks.filter { $0.id == taskID }.count == 1)
        #expect(combined.bookedSeconds == 35 * 60)
        let combinedReport = try await world.environment.time.report(TimeQuery(areaIDs: [math.id, physics.id]))
        #expect(combinedReport.combinedSeconds == 35 * 60)

        // Tatsächliche Löschung in Erinnerungen: zwei Ladevorgänge mindestens 60 s auseinander.
        await world.apple.externalDelete(key)
        try await world.load()
        world.clock.advance(61)
        let after = try await world.load()
        #expect(!after.items.contains { $0.id == taskID })

        kanban.apply(after)
        kanban.select([math.id])
        #expect(!wp0020Cards(kanban.board).contains { $0.id == taskID })
        let history = try #require(kanban.summary)
        let past = history.history.filter { $0.id == taskID }
        #expect(past.count == 1)
        #expect(past.first?.bookedSeconds == 35 * 60)
        #expect(history.bookedSeconds == 35 * 60)

        let report = try await world.environment.time.report(TimeQuery(areaIDs: [math.id]))
        #expect(report.perArea[math.id] == 35 * 60)
        #expect(report.perTask[recordID] == 35 * 60)
    }
}
