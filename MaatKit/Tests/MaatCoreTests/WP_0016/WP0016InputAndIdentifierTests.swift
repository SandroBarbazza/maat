import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0016 — Kennungen und feindliche Eingaben (Fälle 7, 8; L23 Handles; C12 Fehlerantworten).
@Suite("WP_0016 Kennungen, Handles und ungültige Eingaben")
struct WP0016InputAndIdentifierTests {
    private typealias C = WP0016Catalog
    private typealias F = WP0016Fixture
    private typealias J = WP0016JSON
    private typealias T = WP0016Time
    private typealias W = WP0016Titles

    // MARK: Fall 7 — keine Apple-Kennungen, keine maat-IDs von Einträgen

    @Test("Keine Ausgabe enthält Apple-Kennungen, Kalender-IDs oder maat-IDs von Einträgen")
    func noIdentifiersInAnyOutput() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        let sheet = try #require(await world.reminderKey(W.sheet))
        let meeting = try #require(await world.eventKey(W.mondayMeeting))
        try await world.assign(sheet, to: F.areaDatabases)
        try await world.assign(meeting, to: F.areaDatabases)
        try await world.book(sheet, from: T.dec(8, 10), minutes: 35)
        try await world.refresh()
        try await world.allowEverything()

        var outcomes: [(String, ToolOutcome)] = []
        for name in C.all where !C.writeTools.contains(name) {
            outcomes.append((name, await world.callRaw(name, C.sampleArguments(name))))
        }
        let agenda = await world.call(C.listAgenda, ["from": .string("2026-12-07"), "to": .string("2026-12-20")])
        outcomes.append(("agenda", agenda))
        outcomes.append(("deadlines", await world.call(C.listDeadlines, ["day": .string("2026-12-10")])))
        outcomes.append(("tasks", await world.call(C.listTasks, [:])))
        let sheetHandle = try #require(J.handle(agenda, "tasks", titled: W.sheet))
        let meetingHandle = try #require(J.handle(agenda, "events", titled: W.mondayMeeting))
        outcomes.append(("update_task", await world.call(C.updateTask, ["id": .string(sheetHandle), "title": .string("Blatt 5 neu")])))
        outcomes.append(("update_event", await world.call(C.updateEvent, [
            "id": .string(meetingHandle), "start": .string(T.iso(T.dec(14, 13))), "end": .string(T.iso(T.dec(14, 14))),
        ])))
        let created = await world.call(C.createTask, ["title": .string("Lernplan erstellen"), "due": .string("2026-12-11")])
        outcomes.append(("create_task", created))
        let createdEvent = await world.call(C.createEvent, [
            "title": .string("Lernblock Mittwoch"), "start": .string(T.iso(T.dec(16, 14))), "end": .string(T.iso(T.dec(16, 15))),
            "task_ids": .array([.string(sheetHandle)]),
        ])
        outcomes.append(("create_event", createdEvent))
        outcomes.append(("move", await world.call(C.moveBlocks, ["moves": .array([.object([
            "id": .string(meetingHandle), "start": .string(T.iso(T.dec(14, 15))),
        ])])])))

        // Bestätigen, damit der Status ein ausgeführtes Ergebnis nennt.
        let proposalID = try #require(created.proposalID)
        let review = try await world.proposals.review(proposalID)
        let selected = Set(review.proposal.actions.map(\.id))
        _ = try await world.proposals.confirm(
            proposalID, selected: selected, replacing: [:], reviewToken: review.reviewToken, by: WP0016User.confirmation()
        )
        try await world.refresh()
        outcomes.append(("status", await world.call(C.proposalStatus, ["proposal_id": .string(proposalID.description)])))
        outcomes.append(("tasks after", await world.call(C.listTasks, [:])))

        let forbidden = try await world.forbidden()
        #expect(!forbidden.exactStrings.isEmpty)
        for (label, outcome) in outcomes {
            #expect(forbidden.violations(in: outcome.content).isEmpty, "\(label)")
        }
    }

    // MARK: Handles (L23)

    @Test("Handles: kurz, nicht sprechend, je Eintrag verschieden und stabil über Aufrufe und Werkzeuge")
    func handlesAreShortStableAndOpaque() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()

        let first = await world.call(C.listAgenda, ["from": .string("2026-12-07"), "to": .string("2026-12-20")])
        let second = await world.call(C.listAgenda, ["from": .string("2026-12-07"), "to": .string("2026-12-20")])
        let deadlines = await world.call(C.listDeadlines, ["day": .string("2026-12-10")])
        #expect(first.content == second.content)

        let sheetInAgenda = try #require(J.handle(first, "tasks", titled: W.sheet))
        let sheetInDeadlines = try #require(J.handle(deadlines, "deadlines", titled: W.sheet))
        #expect(sheetInAgenda == sheetInDeadlines)
        let meetingInAgenda = try #require(J.handle(first, "events", titled: W.mondayMeeting))
        let meetingAgain = try #require(J.handle(second, "events", titled: W.mondayMeeting))
        #expect(meetingInAgenda == meetingAgain)

        let all = J.entries(first, "events") + J.entries(first, "tasks")
        let handles = all.compactMap { J.string($0["id"]) }
        #expect(handles.count == all.count)
        #expect(Set(handles).count == handles.count)
        for entry in all {
            let handle = J.string(entry["id"]) ?? ""
            let title = J.string(entry["title"]) ?? ""
            #expect(!handle.isEmpty)
            #expect(handle.count <= 16)
            for word in title.split(separator: " ") where word.count >= 4 {
                #expect(!handle.lowercased().contains(word.lowercased()))
            }
        }
    }

    @Test("Apple-Kennungen und maat-IDs sprechen keinen Eintrag an: unknown_id, kein Vorschlag")
    func rawIdentifiersAreUnknown() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        let sheet = try #require(await world.reminderKey(W.sheet))
        let meeting = try #require(await world.eventKey(W.mondayMeeting))
        let sheetRecord = try await world.record(sheet)
        try await world.refresh()
        try await world.allowEverything()
        let before = try await world.probe()

        var candidates = [sheet.localID, sheetRecord.id.description, meeting.localID, "h999999", "zzz", "H1"]
        if let external = sheet.externalID { candidates.append(external) }
        for raw in candidates {
            let task = await world.call(C.updateTask, ["id": .string(raw), "title": .string("Umbenannt")])
            #expect(task.isError, "\(raw)")
            #expect(J.errorCode(task) == "unknown_id", "\(raw)")
            let event = await world.call(C.updateEvent, ["id": .string(raw), "title": .string("Umbenannt")])
            #expect(event.isError, "\(raw)")
            #expect(J.errorCode(event) == "unknown_id", "\(raw)")
        }
        #expect(try await world.changes(since: before).nothingChanged)
        #expect(try await world.proposals.pending().isEmpty)
    }

    @Test("Handle eines Eintrags aus nicht freigegebener Quelle ist nie ausgegeben; geratene Kennungen bleiben unknown_id")
    func guessedHandlesForSecretEntriesFail() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let agenda = await world.call(C.listAgenda, ["from": .string("2026-12-07"), "to": .string("2026-12-20")])
        let issued = Set((J.entries(agenda, "events") + J.entries(agenda, "tasks")).compactMap { J.string($0["id"]) })
        let before = try await world.probe()

        // Mögliche Nachbarn ausgegebener Handles durchprobieren: Kein Aufruf darf einen geheimen Eintrag treffen.
        var guesses: Set<String> = []
        for handle in issued {
            let prefix = handle.prefix { !$0.isNumber }
            for n in 0...60 { guesses.insert("\(prefix)\(n)") }
        }
        for guess in guesses.subtracting(issued) {
            let outcome = await world.call(C.updateTask, ["id": .string(guess), "title": .string("Umbenannt")])
            #expect(outcome.isError || outcome.proposalID != nil, "\(guess)")
            let text = J.text(of: outcome.content)
            for secret in W.secretTexts {
                #expect(!text.contains(secret), "\(guess)")
            }
        }
        // Kein Vorschlag zielt auf einen Eintrag einer nicht freigegebenen Quelle.
        let secretKeys = [await world.reminderKey(W.secretTask), await world.reminderKey(W.secretWeekTask)].compactMap { $0 }
        for proposal in try await world.proposals.pending() {
            for action in proposal.actions {
                for key in secretKeys {
                    #expect(action.target != .apple(key))
                }
                #expect(action.original.map { !F.secretSources.contains($0.calendarID) } ?? true)
            }
        }
        let changes = try await world.changes(since: before)
        #expect(changes.appleWrites == 0)
        #expect(changes.journalKinds.allSatisfy { $0 == .proposal })
    }

    // MARK: Fall 8 — ungültige Eingaben

    @Test("Ungültige Eingaben: invalid_input, kein Abbruch, keine Änderung, keine Inhalte im Fehlertext")
    func invalidInputs() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let agenda = await world.call(C.listAgenda, ["from": .string("2026-12-07"), "to": .string("2026-12-20")])
        let task = try #require(J.handle(agenda, "tasks", titled: W.sheet))
        let event = try #require(J.handle(agenda, "events", titled: W.mondayMeeting))
        let time = JSONValue.string(T.iso(T.dec(14, 13)))
        let before = try await world.probe()

        let cases: [(String, JSONValue)] = [
            (C.listDeadlines, .object([:])),
            (C.listDeadlines, .object(["day": .number(20_261_210)])),
            (C.listDeadlines, .object(["day": .string("2026-12-10"), "extra": .bool(true)])),
            (C.listDeadlines, .string("2026-12-10")),
            (C.listDeadlines, .array([.string("2026-12-10")])),
            (C.listDeadlines, .null),
            (C.listDeadlines, .object(["day": .string("10.12.2026")])),
            (C.listDeadlines, .object(["day": .string("2026-02-30")])),
            (C.getContext, .object(["extra": .number(1)])),
            (C.getContext, .string("jetzt")),
            (C.listSources, .object(["calendar": .string(F.privat)])),
            (C.listAgenda, .object(["from": .string("2026-12-01"), "to": .string("2027-01-01")])),
            (C.listAgenda, .object(["from": .string("2026-12-14")])),
            (C.listAgenda, .object(["from": .string("2026-12-14"), "to": .string("2026-12-20"), "fields": .array([.string("notes")])])),
            (C.findFreeSlots, .object(["from": time, "to": .string(T.iso(T.dec(14, 18)))])),
            (C.findFreeSlots, .object(["from": time, "to": .string(T.iso(T.dec(14, 18))), "min_minutes": .string("90")])),
            (C.findFreeSlots, .object(["from": .string("morgen"), "to": .string(T.iso(T.dec(14, 18))), "min_minutes": .number(90)])),
            (C.listTasks, .object(["status": .string("erledigt")])),
            (C.listTasks, .object(["due_before": .number(5)])),
            (C.listAreas, .object(["include_archived": .bool(true)])),
            (C.timeReport, .object(["from": time])),
            (C.createTask, .object([:])),
            (C.createTask, .object(["title": .number(5)])),
            (C.createTask, .object(["title": .string("Lernen"), "confirmed": .bool(true)])),
            (C.createTask, .object(["title": .string("Lernen"), "recurrence": .object([
                "mode": .string("manchmal"), "frequency": .string("weekly"), "interval": .number(1),
            ])])),
            (C.createTask, .object(["title": .string("Lernen"), "priority": .string("hoch")])),
            (C.createEvent, .object(["title": .string("Lernblock"), "start": time])),
            (C.createEvent, .object(["title": .string("Lernblock"), "start": .string("bald"), "end": time])),
            (C.createEvent, .object(["title": .string("Lernblock"), "start": time, "end": time, "task_ids": .string(task)])),
            (C.updateTask, .object(["title": .string("Umbenannt")])),
            (C.updateTask, .object(["id": .string(task), "completed": .string("ja")])),
            (C.updateTask, .object(["id": .string(task), "delete": .bool(true)])),
            (C.updateEvent, .object(["id": .string(event), "span": .string("forever")])),
            (C.updateEvent, .object(["id": .number(1), "title": .string("Umbenannt")])),
            (C.moveBlocks, .object(["moves": .string("alle")])),
            (C.moveBlocks, .object(["moves": .array([.object(["id": .string(event), "start": time, "extra": .number(1)])])])),
            (C.moveBlocks, .object(["moves": .array([.object(["start": time])])])),
            (C.proposalStatus, .object(["proposal_id": .number(7)])),
            (C.proposalStatus, .object([:])),
        ]
        for (name, arguments) in cases {
            let outcome = await world.callRaw(name, arguments)
            #expect(outcome.isError, "\(name) \(arguments)")
            #expect(J.errorCode(outcome) == "invalid_input", "\(name) \(arguments)")
            #expect(outcome.proposalID == nil, "\(name)")
            let message = J.errorMessage(outcome) ?? ""
            for title in W.allTitles {
                #expect(!message.contains(title), "\(name)")
            }
        }

        let changes = try await world.changes(since: before)
        #expect(changes.nothingChanged)
        #expect(try await world.proposals.pending().isEmpty)
        #expect(world.writing.calls.isEmpty)
    }

    @Test("Fehlerantworten haben die Form aus C12: error.code und error.message, isError gesetzt")
    func errorShape() async throws {
        let world = await WP0016World()
        try await world.allowEverything()
        let outcomes = [
            await world.call("maat_unbekannt"),
            await world.call(C.listDeadlines),
            await world.call(C.updateTask, ["id": .string("h999999"), "title": .string("x")]),
        ]
        let expected = ["not_allowed", "invalid_input", "unknown_id"]
        for (outcome, code) in zip(outcomes, expected) {
            #expect(outcome.isError)
            let content = try #require(J.object(outcome.content))
            #expect(Set(content.keys) == ["error"])
            let error = try #require(J.object(content["error"]))
            #expect(J.string(error["code"]) == code)
            #expect(J.string(error["message"]).map { !$0.isEmpty } == true)
            #expect(outcome.sourceTags.isEmpty)
            #expect(outcome.proposalID == nil)
        }
    }
}
