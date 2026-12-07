import Foundation
import Testing
import MaatCore
import MaatFakes

/// Vergibt Handles für `ReadScope.answer` und merkt sich, für welche Einträge sie angefragt wurden.
private final class WP0016HandleBook {
    private(set) var issued: [PlanItemID: String] = [:]
    private(set) var requested: [PlanItemID] = []

    func handle(_ id: PlanItemID) -> String {
        requested.append(id)
        if let existing = issued[id] { return existing }
        let next = "t\(issued.count + 1)"
        issued[id] = next
        return next
    }
}

/// v1/WP_0016 — `ReadScope.answer` ist rein, minimiert und nennt die beteiligten Kalender (Fall 10; C10, C12).
@Suite("WP_0016 ReadScope")
struct WP0016ReadScopeTests {
    private typealias F = WP0016Fixture
    private typealias J = WP0016JSON
    private typealias T = WP0016Time
    private typealias W = WP0016Titles

    private func policy(_ sources: Set<String> = WP0016Fixture.allowedSources) -> ModelAccessPolicy {
        ModelAccessPolicy(id: ModelAccessPolicy.singletonID, allowedCalendarIDs: sources,
                          allowedActions: WP0016Fixture.allActions, updatedAt: WP0016Time.now)
    }

    private func outcome(_ result: ScopedResult) -> ToolOutcome {
        ToolOutcome(content: result.content, isError: false, sourceTags: result.sourceTags)
    }

    private func secretIDs(_ snapshot: PlanningSnapshot) -> Set<PlanItemID> {
        Set(snapshot.items.filter { F.secretSources.contains($0.calendarID) }.map(\.id))
    }

    private func expectNoHidden(_ result: ScopedResult) {
        let text = J.text(of: result.content)
        for secret in W.secretTexts {
            #expect(!text.contains(secret))
        }
        for note in W.notesAndLocations {
            #expect(!text.contains(note))
        }
    }

    @Test("Agenda: rein und wiederholbar; sourceTags sind die Kalender der Antwort; Handles aus der Vorgabe")
    func agendaIsPureAndTagged() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        let snapshot = try await world.refresh()
        #expect(snapshot.items.contains { $0.title == W.blockWeek })
        let book = WP0016HandleBook()

        let first = try ReadScope.answer(.agenda(from: T.day(14), to: T.day(20)), snapshot: snapshot, policy: policy(),
                                         time: nil, handle: book.handle, calendar: T.calendar)
        let second = try ReadScope.answer(.agenda(from: T.day(14), to: T.day(20)), snapshot: snapshot, policy: policy(),
                                          time: nil, handle: book.handle, calendar: T.calendar)
        #expect(first == second)
        #expect(first.sourceTags == [F.uni, F.abo, F.listUni])
        let result = outcome(first)
        #expect(Set(J.titles(result, "events")) == [W.blockWeek, W.mondayMeeting, W.sundayReading, W.hostileEvent, W.aboEvent])
        #expect(J.titles(result, "tasks") == [W.weekTask])
        let ids = Set((J.entries(result, "events") + J.entries(result, "tasks")).compactMap { J.string($0["id"]) })
        #expect(ids.isSubset(of: Set(book.issued.values)))
        #expect(ids.count == 6)
        #expect(Set(book.requested).isDisjoint(with: secretIDs(snapshot)))
        expectNoHidden(first)
    }

    @Test("Fristen: nur der lokale Tag, nur freigegebene Quellen, ohne Notizen")
    func deadlinesScoped() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        let snapshot = try await world.refresh()
        let book = WP0016HandleBook()

        let answer = try ReadScope.answer(.deadlines(day: T.day(10)), snapshot: snapshot, policy: policy(),
                                          time: nil, handle: book.handle, calendar: T.calendar)
        let result = outcome(answer)
        #expect(Set(J.titles(result, "deadlines")) == [W.sheet, W.report, W.projectDeadline, W.lateTask, W.eventDeadline])
        #expect(answer.sourceTags == [F.uni, F.listUni])
        #expect(Set(book.requested).isDisjoint(with: secretIDs(snapshot)))
        expectNoHidden(answer)

        let narrower = try ReadScope.answer(.deadlines(day: T.day(10)), snapshot: snapshot, policy: policy([F.listUni]),
                                            time: nil, handle: book.handle, calendar: T.calendar)
        #expect(Set(J.titles(outcome(narrower), "deadlines")) == [W.sheet, W.report, W.projectDeadline, W.lateTask])
        #expect(narrower.sourceTags == [F.listUni])
    }

    @Test("Freie Fenster: nur start, end, minutes; nur freigegebene Kalender belegen")
    func freeSlotsScoped() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        let snapshot = try await world.refresh()
        let book = WP0016HandleBook()

        let answer = try ReadScope.answer(
            .freeSlots(interval: DateInterval(start: T.dec(9, 8), end: T.dec(9, 23, 30)), minMinutes: 90),
            snapshot: snapshot, policy: policy(), time: nil, handle: book.handle, calendar: T.calendar
        )
        let slots = J.entries(outcome(answer), "slots")
        #expect(slots.count == 2)
        #expect(slots.allSatisfy { Set($0.keys) == ["start", "end", "minutes"] })
        #expect(T.parse(J.string(slots.first?["start"])) == T.dec(9, 10, 30))
        #expect(T.parse(J.string(slots.last?["end"])) == T.dec(9, 22))
        #expect(answer.sourceTags.isSubset(of: F.allowedSources))
        #expect(book.requested.isEmpty)
        for text in J.stringLeaves(in: answer.content) {
            #expect(T.parse(text) != nil)
        }
    }

    @Test("Bereiche und Zeitbericht: Bereiche mit maat-ID; Zeit nur für Aufgaben freigegebener Listen")
    func areasAndTimeScoped() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        let sheet = try #require(await world.reminderKey(W.sheet))
        let secret = try #require(await world.reminderKey(W.secretTask))
        let sheetRecord = try await world.record(sheet)
        let secretRecord = try await world.record(secret)
        let snapshot = try await world.refresh()
        let book = WP0016HandleBook()

        let areas = try ReadScope.answer(.areas, snapshot: snapshot, policy: policy(), time: nil,
                                         handle: book.handle, calendar: T.calendar)
        let areaIDs = Set(J.entries(outcome(areas), "areas").compactMap { J.uuid($0["id"]) })
        #expect(areaIDs == [F.areaDatabases.raw, F.areaHaushalt.raw])

        let report = TimeReport(perTask: [sheetRecord.id: 2_100, secretRecord.id: 1_200], perBlock: [:], perArea: [:],
                                combinedSeconds: 3_300)
        let time = try ReadScope.answer(.timeReport(interval: DateInterval(start: T.dec(7, 0), end: T.dec(9, 8)), areaID: nil),
                                        snapshot: snapshot, policy: policy(), time: report, handle: book.handle, calendar: T.calendar)
        let timeOutcome = outcome(time)
        #expect(J.titles(timeOutcome, "tasks") == [W.sheet])
        #expect(J.number(J.entry(timeOutcome, "tasks", titled: W.sheet)?["minutes"]) == 35)
        #expect(!book.requested.contains(.record(secretRecord.id)))
        expectNoHidden(time)
        #expect(time.sourceTags.isDisjoint(with: F.secretSources))
    }

    @Test("Ohne freigegebene Quellen: keine Einträge")
    func noSourcesNoEntries() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        let snapshot = try await world.refresh()
        let book = WP0016HandleBook()

        let agenda = try ReadScope.answer(.agenda(from: T.day(7), to: T.day(20)), snapshot: snapshot, policy: policy([]),
                                          time: nil, handle: book.handle, calendar: T.calendar)
        #expect(J.entries(outcome(agenda), "events").isEmpty)
        #expect(J.entries(outcome(agenda), "tasks").isEmpty)
        #expect(agenda.sourceTags.isEmpty)
        let tasks = try ReadScope.answer(.tasks(areaID: nil, column: nil, dueBefore: nil), snapshot: snapshot,
                                         policy: policy([]), time: nil, handle: book.handle, calendar: T.calendar)
        #expect(J.entries(outcome(tasks), "tasks").isEmpty)
        #expect(book.requested.isEmpty)
    }
}
