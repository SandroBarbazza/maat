import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0016 — Ziel ohne Angabe nach L34 über den Apple-Standard (Entscheid O7, Weg 1):
/// `PlanningSnapshot.defaultCalendarIDs`, Prüfung im Gateway, Ziel zum Zeitpunkt des Vorschlags festgehalten.
@Suite("WP_0016 Standardziel (O7)")
struct WP0016DefaultTargetTests {
    private typealias C = WP0016Catalog
    private typealias F = WP0016Fixture
    private typealias J = WP0016JSON
    private typealias T = WP0016Time

    private func confirmAll(_ world: WP0016World, _ id: MaatID) async throws -> Proposal {
        let review = try await world.proposals.review(id)
        return try await WP0016User.confirm(
            world.proposals, id, selected: Set(review.proposal.actions.map(\.id)), token: review.reviewToken
        ).get()
    }

    private func reminderCalendar(_ world: WP0016World, _ title: String) async -> String? {
        await world.apple.storedReminders().first { $0.title == title }?.key.calendarID
    }

    private func eventCalendar(_ world: WP0016World, _ title: String) async -> String? {
        await world.apple.storedEvents().first { $0.title == title }?.key.calendarID
    }

    private func createEventArguments(_ title: String) -> [String: JSONValue] {
        ["title": .string(title), "start": .string(T.iso(T.dec(10, 10))), "end": .string(T.iso(T.dec(10, 11)))]
    }

    // MARK: 1 — Engine

    @Test("Engine: der Snapshot nennt Standardliste und Standardkalender, folgt Änderungen, ohne Standard fehlt der Eintrag")
    func engineReportsDefaults() async throws {
        let world = await WP0016World()

        let first = try await world.refresh()
        #expect(first.defaultCalendarIDs[.event] == F.uni)
        #expect(first.defaultCalendarIDs[.reminder] == F.listUni)

        await world.apple.setDefaultCalendar(F.abo, for: .event)
        await world.apple.setDefaultCalendar(F.listRO, for: .reminder)
        let second = try await world.refresh()
        #expect(second.defaultCalendarIDs[.event] == F.abo)
        #expect(second.defaultCalendarIDs[.reminder] == F.listRO)

        await world.apple.setDefaultCalendar(nil, for: .reminder)
        let third = try await world.refresh()
        #expect(third.defaultCalendarIDs[.reminder] == nil)
        #expect(third.defaultCalendarIDs[.event] == F.abo)
        #expect(await world.engine.snapshot().defaultCalendarIDs[.reminder] == nil)
    }

    // MARK: 2 — Standard freigegeben

    @Test("Standard freigegeben, andere Quellen derselben Art nicht: Vorschlag mit ausdrücklichem Ziel; Eintrag landet in der Standardquelle")
    func approvedDefaultIsUsedAndWritten() async throws {
        let world = await WP0016World()
        try await world.refresh()
        try await world.allowEverything()

        let task = await world.call(C.createTask, ["title": .string("Standardliste Aufgabe")])
        let event = await world.call(C.createEvent, createEventArguments("Standardkalender Termin"))
        let taskID = try #require(task.proposalID)
        let eventID = try #require(event.proposalID)
        #expect(await world.apple.writeCount() == 0)

        let pending = try await world.proposals.pending()
        let taskAction = try #require(pending.first { $0.id == taskID }?.actions.first)
        let eventAction = try #require(pending.first { $0.id == eventID }?.actions.first)
        if case .createTask(let draft) = taskAction.payload {
            #expect(draft.listID == F.listUni)
        } else {
            Issue.record("Nutzlast ist kein createTask")
        }
        if case .createEvent(let draft) = eventAction.payload {
            #expect(draft.calendarID == F.uni)
        } else {
            Issue.record("Nutzlast ist kein createEvent")
        }

        _ = try await confirmAll(world, taskID)
        _ = try await confirmAll(world, eventID)
        #expect(await reminderCalendar(world, "Standardliste Aufgabe") == F.listUni)
        #expect(await eventCalendar(world, "Standardkalender Termin") == F.uni)
    }

    // MARK: 3 — Standard nicht freigegeben oder unbekannt

    @Test("Standard nicht freigegeben (andere Quelle freigegeben): not_allowed, nichts gespeichert, Apple unverändert")
    func unapprovedDefaultIsRejected() async throws {
        let world = await WP0016World()
        await world.apple.setDefaultCalendar(F.listSecret, for: .reminder)
        await world.apple.setDefaultCalendar(F.privat, for: .event)
        try await world.refresh()
        try await world.allowEverything()
        let before = try await world.probe()

        let task = await world.call(C.createTask, ["title": .string("Geheimliste Ziel")])
        let event = await world.call(C.createEvent, createEventArguments("Geheimkalender Ziel"))
        for outcome in [task, event] {
            #expect(outcome.isError)
            #expect(J.errorCode(outcome) == "not_allowed")
            #expect(outcome.proposalID == nil)
            #expect(!J.text(of: outcome.content).contains(F.listSecretTitle))
            #expect(!J.text(of: outcome.content).contains(F.privatTitle))
        }
        #expect(try await world.changes(since: before).nothingChanged)
        #expect(try await world.proposals.pending().isEmpty)
    }

    @Test("Standard unbekannt: not_allowed, nichts gespeichert")
    func unknownDefaultIsRejected() async throws {
        let world = await WP0016World()
        await world.apple.setDefaultCalendar(nil, for: .reminder)
        await world.apple.setDefaultCalendar(nil, for: .event)
        try await world.refresh()
        try await world.allowEverything()
        let before = try await world.probe()

        let task = await world.call(C.createTask, ["title": .string("Ohne Standard Aufgabe")])
        let event = await world.call(C.createEvent, createEventArguments("Ohne Standard Termin"))
        for outcome in [task, event] {
            #expect(outcome.isError)
            #expect(J.errorCode(outcome) == "not_allowed")
            #expect(outcome.proposalID == nil)
        }
        #expect(try await world.changes(since: before).nothingChanged)
        #expect(try await world.proposals.pending().isEmpty)
    }

    // MARK: 4 — Ziel zum Zeitpunkt des Vorschlags

    @Test("Ziel festgehalten: wechselt der Apple-Standard vor der Bestätigung, landet der Eintrag in der geprüften Quelle")
    func targetFixedAtProposalTime() async throws {
        let world = await WP0016World()
        try await world.refresh()
        try await world.allowEverything()
        let task = await world.call(C.createTask, ["title": .string("Festes Ziel Aufgabe")])
        let event = await world.call(C.createEvent, createEventArguments("Festes Ziel Termin"))
        let taskID = try #require(task.proposalID)
        let eventID = try #require(event.proposalID)

        await world.apple.setDefaultCalendar(F.listSecret, for: .reminder)
        await world.apple.setDefaultCalendar(F.privat, for: .event)
        try await world.refresh()

        _ = try await confirmAll(world, taskID)
        _ = try await confirmAll(world, eventID)
        #expect(await reminderCalendar(world, "Festes Ziel Aufgabe") == F.listUni)
        #expect(await eventCalendar(world, "Festes Ziel Termin") == F.uni)
        #expect(await world.apple.storedReminders().allSatisfy { $0.key.calendarID != F.listSecret })
        #expect(await world.apple.storedEvents().allSatisfy { $0.key.calendarID != F.privat })
    }
}
