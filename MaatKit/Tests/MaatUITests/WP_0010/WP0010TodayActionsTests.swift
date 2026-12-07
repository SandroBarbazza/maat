import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

private typealias F = WP0010Fixtures

/// Die Schreib- und Umplanungsfassaden sind unberührt.
@MainActor
private func noWriteOrReschedule(_ world: UITestEnvironment) -> Bool {
    world.writing.calls.isEmpty && world.rescheduling.calls.isEmpty
}

@Suite("WP_0010 TodayModel: Abhaken, Öffnen, Verschieben, Erstellen, Timer und Zugriff", .timeLimit(.minutes(1)))
@MainActor
struct WP0010TodayActionsTests {
    // MARK: toggleCompleted

    @Test("toggleCompleted: offene Aufgabe → writing.setCompleted(id, true), genau einmal")
    func toggleOpenTask() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let aufgabe = F.task("Übungsblatt abgeben", due: F.due(F.monday))
        let snapshot = F.snapshot([aufgabe])
        world.reading.snapshotValue = snapshot
        model.apply(snapshot)

        await model.toggleCompleted(aufgabe.id)

        #expect(world.writing.calls == [.setCompleted(aufgabe.id, true)])
        #expect(world.rescheduling.calls.isEmpty)
        #expect(model.errorMessage == nil)
    }

    @Test("toggleCompleted: erledigte Aufgabe → writing.setCompleted(id, false)")
    func toggleCompletedTask() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let erledigt = F.task("Wäsche machen", due: F.due(F.monday), isCompleted: true)
        let snapshot = F.snapshot([erledigt])
        world.reading.snapshotValue = snapshot
        model.apply(snapshot)

        await model.toggleCompleted(erledigt.id)

        #expect(world.writing.calls == [.setCompleted(erledigt.id, false)])
        #expect(model.errorMessage == nil)
    }

    @Test("toggleCompleted: überfällige Aufgabe wird über den Dienst erledigt")
    func toggleOverdueTask() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let alt = F.task("Formular einreichen", due: F.due(F.day(2026, 12, 3)))
        let snapshot = F.snapshot([alt])
        world.reading.snapshotValue = snapshot
        model.apply(snapshot)

        await model.toggleCompleted(alt.id)

        #expect(world.writing.calls == [.setCompleted(alt.id, true)])
    }

    @Test("toggleCompleted: Fehler des Dienstes → errorMessage, die Anzeige bleibt beim tatsächlichen Stand")
    func toggleFailureShowsErrorAndKeepsState() async throws {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let aufgabe = F.task("Velo flicken", due: F.due(F.monday))
        let snapshot = F.snapshot([aufgabe])
        world.reading.snapshotValue = snapshot
        model.apply(snapshot)
        world.writing.fail(.setCompleted, with: MaatError.saveFailed("Testgrund"))

        await model.toggleCompleted(aufgabe.id)
        await settle()

        #expect(world.writing.count(.setCompleted) == 1)
        let message = try #require(model.errorMessage)
        #expect(!message.isEmpty)
        let shown = try #require(F.find(aufgabe.id, in: model.plan))
        #expect(shown.reminder?.isCompleted == false)
        #expect(shown.kanban == aufgabe.kanban)
        #expect(model.plan.due.map(\.id) == [aufgabe.id])
    }

    @Test("toggleCompleted: fehlender Zugriff des Dienstes wird gemeldet, nichts als erledigt angezeigt")
    func toggleAccessDenied() async throws {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let aufgabe = F.task("Zimmer aufräumen", due: F.due(F.monday))
        let snapshot = F.snapshot([aufgabe])
        world.reading.snapshotValue = snapshot
        model.apply(snapshot)
        world.writing.fail(.setCompleted, with: MaatError.accessDenied(.reminder))

        await model.toggleCompleted(aufgabe.id)
        await settle()

        #expect(model.errorMessage?.isEmpty == false)
        let shown = try #require(F.find(aufgabe.id, in: model.plan))
        #expect(shown.reminder?.isCompleted == false)
    }

    @Test("Schreibgeschützt: toggleCompleted ruft den Dienst und meldet dessen Fehler")
    func toggleReadOnlyReportsServiceError() async throws {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let geteilt = F.task("Geteilte Aufgabe", due: F.due(F.monday), isReadOnly: true)
        let snapshot = F.snapshot([geteilt])
        world.reading.snapshotValue = snapshot
        model.apply(snapshot)
        world.writing.fail(.setCompleted, with: MaatError.readOnly(calendarID: geteilt.calendarID))

        await model.toggleCompleted(geteilt.id)
        await settle()

        #expect(world.writing.calls == [.setCompleted(geteilt.id, true)])
        #expect(model.errorMessage?.isEmpty == false)
        let shown = try #require(F.find(geteilt.id, in: model.plan))
        #expect(shown.reminder?.isCompleted == false)
    }

    // MARK: open

    @Test("open: Sheet .editor(.edit(id)), ohne Schreiben")
    func openPresentsEditor() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = TodayModel(environment: world.environment, navigation: navigation)
        let termin = F.event("Seminar", F.at(2026, 12, 7, 10), minutes: 60)
        model.apply(F.snapshot([termin]))

        model.open(termin.id)
        await settle()

        #expect(navigation.sheet == .editor(.edit(termin.id)))
        #expect(noWriteOrReschedule(world))
        #expect(world.timer.calls.isEmpty)
    }

    // MARK: requestMove

    @Test("requestMove: Sheet .reschedule mit einem BlockMove auf den gewünschten Beginn; kein Schreiben")
    func requestMovePresentsRescheduleOnly() async throws {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = TodayModel(environment: world.environment, navigation: navigation)
        let block = F.event("Arbeitsblock Bericht", F.at(2026, 12, 7, 10), minutes: 90, isWorkBlock: true)
        let snapshot = F.snapshot([block])
        world.reading.snapshotValue = snapshot
        model.apply(snapshot)
        let ziel = F.at(2026, 12, 7, 15, 30)
        await settle()
        let callsBefore = world.totalCallCount

        model.requestMove(block.id, toStart: ziel)
        await settle()

        guard case .reschedule(let request)? = navigation.sheet else {
            Issue.record("Erwartet: Sheet .reschedule")
            return
        }
        #expect(request.moves.count == 1)
        let move = try #require(request.moves.first)
        #expect(move.item == block.id)
        #expect(move.newStart == ziel)
        #expect(move.newEnd == nil || move.newEnd == ziel.addingTimeInterval(90 * 60))
        #expect(noWriteOrReschedule(world))
        #expect(world.timer.calls.isEmpty)
        #expect(world.totalCallCount == callsBefore)
    }

    @Test("requestMove: ein bereits offenes Sheet wird durch die Umplanung ersetzt, nichts geschrieben")
    func requestMoveReplacesSheet() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = TodayModel(environment: world.environment, navigation: navigation)
        let termin = F.event("Lerngruppe", F.at(2026, 12, 7, 16), minutes: 60)
        model.apply(F.snapshot([termin]))
        model.open(termin.id)

        model.requestMove(termin.id, toStart: F.at(2026, 12, 8, 9))
        await settle()

        guard case .reschedule(let request)? = navigation.sheet else {
            Issue.record("Erwartet: Sheet .reschedule")
            return
        }
        #expect(request.moves.map(\.item) == [termin.id])
        #expect(request.moves.map(\.newStart) == [F.at(2026, 12, 8, 9)])
        #expect(noWriteOrReschedule(world))
    }

    @Test("Schreibgeschützt: requestMove öffnet die Umplanung, ohne zu schreiben")
    func requestMoveReadOnly() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = TodayModel(environment: world.environment, navigation: navigation)
        let abo = F.event("Kolloquium", F.at(2026, 12, 7, 16), minutes: 60, calendarID: "kalender-abo", isReadOnly: true)
        model.apply(F.snapshot([abo]))

        model.requestMove(abo.id, toStart: F.at(2026, 12, 7, 17))
        await settle()

        guard case .reschedule(let request)? = navigation.sheet else {
            Issue.record("Erwartet: Sheet .reschedule")
            return
        }
        #expect(request.moves.map(\.item) == [abo.id])
        #expect(request.moves.map(\.newStart) == [F.at(2026, 12, 7, 17)])
        #expect(noWriteOrReschedule(world))
    }

    // MARK: newTask, newEvent

    @Test("newTask(): Ausgangswert ohne Vorgaben (keine Fälligkeit, keine Vormerkung)")
    func newTaskWithoutDefaults() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        navigation.focusDay = F.day(2026, 12, 9)
        let model = TodayModel(environment: world.environment, navigation: navigation)
        model.apply(F.snapshot([]))

        model.newTask()
        await settle()

        #expect(navigation.sheet == .editor(.newTask(NewTaskSeed())))
        #expect(noWriteOrReschedule(world))
    }

    @Test("newEvent mit Beginn und Dauer: Ausgangswert mit genau diesem Beginn und dieser Dauer")
    func newEventWithGesture() async throws {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = TodayModel(environment: world.environment, navigation: navigation)
        model.apply(F.snapshot([]))
        let beginn = F.at(2026, 12, 7, 14, 15)

        model.newEvent(start: beginn, minutes: 75)
        await settle()

        guard case .editor(.newEvent(let seed))? = navigation.sheet else {
            Issue.record("Erwartet: Sheet .editor(.newEvent)")
            return
        }
        #expect(seed.start == beginn)
        #expect(seed.end == beginn.addingTimeInterval(75 * 60))
        #expect(noWriteOrReschedule(world))
    }

    @Test("newEvent über die Zeitumstellung: Dauer in echten Minuten")
    func newEventAcrossDSTChange() async {
        let world = F.world(at: F.at(2026, 10, 24, 20))
        let navigation = world.makeNavigation()
        let model = TodayModel(environment: world.environment, navigation: navigation)
        model.apply(F.snapshot([], around: F.at(2026, 10, 24, 20)))
        let beginn = F.at(2026, 10, 24, 23, 30)

        model.newEvent(start: beginn, minutes: 240)

        guard case .editor(.newEvent(let seed))? = navigation.sheet else {
            Issue.record("Erwartet: Sheet .editor(.newEvent)")
            return
        }
        #expect(seed.start == beginn)
        #expect(seed.end == beginn.addingTimeInterval(240 * 60))
    }

    @Test("newEvent ohne Werte: Beginn und Ende bleiben leer (keine erfundenen Zeiten)")
    func newEventWithoutGesture() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = TodayModel(environment: world.environment, navigation: navigation)
        let termin = F.event("Seminar", F.at(2026, 12, 7, 10), minutes: 60)
        model.apply(F.snapshot([termin]))

        model.newEvent(start: nil, minutes: nil)
        await settle()

        guard case .editor(.newEvent(let seed))? = navigation.sheet else {
            Issue.record("Erwartet: Sheet .editor(.newEvent)")
            return
        }
        #expect(seed.start == nil)
        #expect(seed.end == nil)
        #expect(noWriteOrReschedule(world))
    }

    @Test("newEvent nur mit Beginn: Ende bleibt leer; nur mit Dauer: Beginn und Ende bleiben leer")
    func newEventPartialGesture() {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let navigation = world.makeNavigation()
        let model = TodayModel(environment: world.environment, navigation: navigation)
        model.apply(F.snapshot([]))
        let beginn = F.at(2026, 12, 7, 9, 45)

        model.newEvent(start: beginn, minutes: nil)
        if case .editor(.newEvent(let seed))? = navigation.sheet {
            #expect(seed.start == beginn)
            #expect(seed.end == nil)
        } else {
            Issue.record("Erwartet: Sheet .editor(.newEvent)")
        }

        navigation.dismissSheet()
        model.newEvent(start: nil, minutes: 30)
        if case .editor(.newEvent(let seed))? = navigation.sheet {
            #expect(seed.start == nil)
            #expect(seed.end == nil)
        } else {
            Issue.record("Erwartet: Sheet .editor(.newEvent)")
        }
    }

    // MARK: startTimer

    @Test("startTimer: Aufgabe startet .task(id)")
    func startTimerForTask() async throws {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let aufgabe = F.task("Zusammenfassung schreiben", due: F.due(F.monday))
        model.apply(F.snapshot([aufgabe]))

        await model.startTimer(aufgabe.id)

        #expect(world.timer.count(.start) == 1)
        guard case .start(let target, _)? = world.timer.calls.first(where: { $0.method == .start }) else {
            Issue.record("Erwartet: timer.start")
            return
        }
        #expect(target == .task(aufgabe.id))
        #expect(model.errorMessage == nil)
        #expect(noWriteOrReschedule(world))
    }

    @Test("startTimer: Arbeitsblock startet .block(id, activeTask: nil)")
    func startTimerForWorkBlock() async throws {
        let world = F.world(at: F.at(2026, 12, 7, 9, 50))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let block = F.event("Arbeitsblock Thesis", F.at(2026, 12, 7, 10), minutes: 120, isWorkBlock: true)
        model.apply(F.snapshot([block]))

        await model.startTimer(block.id)

        #expect(world.timer.count(.start) == 1)
        guard case .start(let target, _)? = world.timer.calls.first(where: { $0.method == .start }) else {
            Issue.record("Erwartet: timer.start")
            return
        }
        #expect(target == .block(block.id, activeTask: nil))
        #expect(model.errorMessage == nil)
        #expect(noWriteOrReschedule(world))
    }

    @Test("startTimer: ein Fehler des Dienstes erscheint als errorMessage")
    func startTimerFailure() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let aufgabe = F.task("Vortrag üben", due: F.due(F.monday))
        model.apply(F.snapshot([aufgabe]))
        world.timer.fail(.start, with: MaatError.unavailable("Testgrund"))

        await model.startTimer(aufgabe.id)

        #expect(world.timer.count(.start) == 1)
        #expect(model.errorMessage?.isEmpty == false)
    }

    // MARK: requestAccess

    @Test("requestAccess ruft reading.requestAccess und übernimmt das Ergebnis")
    func requestAccessTakesResult() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let ohne = UIFixtures.snapshot(
            access: [.event: .notDetermined, .reminder: .fullAccess],
            issues: [.accessMissing(.event)]
        )
        let mit = UIFixtures.snapshot(access: [.event: .fullAccess, .reminder: .fullAccess])
        world.reading.snapshotValue = ohne
        world.reading.accessAnswers = [.event: .fullAccess]
        let reading = world.reading
        // Stimmige Welt: Nach der Anfrage liefert das Lesen den neuen Stand.
        world.reading.onCall { call in
            if case .requestAccess = call {
                reading.snapshotValue = mit
            }
        }
        model.apply(ohne)
        #expect(model.access[.event] == .notDetermined)

        await model.requestAccess(.event)

        #expect(world.reading.requestedAccess == [.event])
        #expect(model.access[.event] == .fullAccess)
        #expect(model.errorMessage == nil)
        #expect(world.writing.calls.isEmpty)
    }

    @Test("requestAccess: verweigert bleibt sichtbar als Stand")
    func requestAccessDenied() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let ohne = UIFixtures.snapshot(
            access: [.event: .fullAccess, .reminder: .notDetermined],
            issues: [.accessMissing(.reminder)]
        )
        let verweigert = UIFixtures.snapshot(
            access: [.event: .fullAccess, .reminder: .denied],
            issues: [.accessMissing(.reminder)]
        )
        world.reading.snapshotValue = ohne
        world.reading.accessAnswers = [.reminder: .denied]
        let reading = world.reading
        world.reading.onCall { call in
            if case .requestAccess = call {
                reading.snapshotValue = verweigert
            }
        }
        model.apply(ohne)

        await model.requestAccess(.reminder)

        #expect(world.reading.requestedAccess == [.reminder])
        #expect(model.access[.reminder] == .denied)
        #expect(model.access[.event] == .fullAccess)
        #expect(F.isEmpty(model.plan))
    }

    @Test("requestAccess: ein Fehler erscheint als errorMessage, der Zugriffsstand bleibt")
    func requestAccessFailure() async {
        let world = F.world(at: F.at(2026, 12, 7, 8))
        let model = TodayModel(environment: world.environment, navigation: world.makeNavigation())
        let ohne = UIFixtures.snapshot(
            access: [.event: .notDetermined, .reminder: .notDetermined],
            issues: [.accessMissing(.event), .accessMissing(.reminder)]
        )
        world.reading.snapshotValue = ohne
        world.reading.fail(.requestAccess, with: MaatError.unavailable("Testgrund"))
        model.apply(ohne)

        await model.requestAccess(.event)

        #expect(world.reading.requestedAccess == [.event])
        #expect(model.access[.event] == .notDetermined)
        #expect(model.errorMessage?.isEmpty == false)
    }
}
