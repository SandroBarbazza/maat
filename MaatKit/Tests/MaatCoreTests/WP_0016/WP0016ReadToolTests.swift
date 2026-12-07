import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0016 — lesende Werkzeuge: nur Zweck, Zeitraum, Felder und freigegebene Quellen
/// (Fälle 3, 4, 5, 6, 9, 11; C12 Ausgaben).
@Suite("WP_0016 Lesende Werkzeuge und Minimierung")
struct WP0016ReadToolTests {
    private typealias C = WP0016Catalog
    private typealias F = WP0016Fixture
    private typealias J = WP0016JSON
    private typealias T = WP0016Time
    private typealias W = WP0016Titles

    /// Keine Notizen, Orte und nichts aus nicht freigegebenen Quellen in der Ausgabe.
    private func expectNoHiddenContent(_ outcome: ToolOutcome, _ label: String) {
        let text = J.text(of: outcome.content)
        for secret in W.secretTexts {
            #expect(!text.contains(secret), "\(label)")
        }
        for note in W.notesAndLocations {
            #expect(!text.contains(note), "\(label)")
        }
        #expect(outcome.sourceTags.isDisjoint(with: F.secretSources), "\(label)")
    }

    private func expectKeys(_ outcome: ToolOutcome, top: Set<String>, list: String, entry: Set<String>) {
        let content = J.object(outcome.content) ?? [:]
        #expect(Set(content.keys).isSubset(of: top), "\(Set(content.keys).subtracting(top))")
        for item in J.entries(outcome, list) {
            #expect(Set(item.keys).isSubset(of: entry), "\(Set(item.keys).subtracting(entry))")
        }
    }

    private func slots(_ outcome: ToolOutcome) -> [(start: Date?, end: Date?, minutes: Double?)] {
        J.entries(outcome, "slots").map { (T.parse(J.string($0["start"])), T.parse(J.string($0["end"])), J.number($0["minutes"])) }
    }

    private func freeSlots(_ world: WP0016World, _ from: Date, _ to: Date, _ minutes: Int) async -> ToolOutcome {
        await world.call(C.findFreeSlots, [
            "from": .string(T.iso(from)), "to": .string(T.iso(to)), "min_minutes": .number(Double(minutes)),
        ])
    }

    // MARK: Fall 3 — «Morgen» (P10)

    @Test("Morgen (P10): nur Fristen und fällige Aufgaben des nächsten lokalen Tages aus freigegebenen Quellen")
    func deadlinesTomorrow() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()

        let outcome = await world.call(C.listDeadlines, ["day": .string("2026-12-10")])
        #expect(!outcome.isError)
        #expect(J.string(J.object(outcome.content)?["day"]) == "2026-12-10")
        #expect(Set(J.titles(outcome, "deadlines")) == [W.sheet, W.report, W.projectDeadline, W.lateTask, W.eventDeadline])
        #expect(J.titles(outcome, "deadlines").count == 5)
        #expect(J.string(J.entry(outcome, "deadlines", titled: W.projectDeadline)?["kind"]) == "deadline")
        #expect(J.string(J.entry(outcome, "deadlines", titled: W.eventDeadline)?["kind"]) == "deadline")
        #expect(J.string(J.entry(outcome, "deadlines", titled: W.sheet)?["kind"]) == "task")
        #expect(J.string(J.entry(outcome, "deadlines", titled: W.report)?["kind"]) == "task")
        for entry in J.entries(outcome, "deadlines") {
            #expect(J.bool(entry["completed"]) == false)
            #expect(J.string(entry["id"]) != nil)
        }
        expectKeys(outcome, top: ["day", "deadlines"], list: "deadlines",
                   entry: ["id", "title", "due", "kind", "areas", "completed"])
        expectNoHiddenContent(outcome, "deadlines")
        #expect(outcome.sourceTags == [F.uni, F.listUni])
    }

    @Test("Morgen nur mit readReminders: die Kalenderfrist fehlt (Kalenderfristen brauchen zusätzlich readEvents)")
    func deadlinesWithoutReadEvents() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allow(F.allowedSources, [.readReminders])

        let outcome = await world.call(C.listDeadlines, ["day": .string("2026-12-10")])
        #expect(!outcome.isError)
        #expect(Set(J.titles(outcome, "deadlines")) == [W.sheet, W.report, W.projectDeadline, W.lateTask])
        expectNoHiddenContent(outcome, "deadlines")
        #expect(outcome.sourceTags == [F.listUni])
    }

    @Test("Fristen: eine nicht freigegebene Liste liefert nichts, auch nicht bei voller Aktionsfreigabe")
    func deadlinesRespectSourceApproval() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allow([F.uni], F.allActions)

        let outcome = await world.call(C.listDeadlines, ["day": .string("2026-12-10")])
        #expect(!outcome.isError)
        #expect(J.titles(outcome, "deadlines") == [W.eventDeadline])
        #expect(outcome.sourceTags == [F.uni])
    }

    // MARK: Fall 4 — «90 Minuten frei»

    @Test("90 Minuten frei: nur start, end, minutes; Fenster ab der Mindestdauer; geheimer Termin belegt nicht")
    func freeSlotsMinimal() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()

        let outcome = await freeSlots(world, T.dec(9, 8), T.dec(9, 23, 30), 90)
        #expect(!outcome.isError)
        let found = slots(outcome)
        #expect(found.count == 2)
        #expect(found.first?.start == T.dec(9, 10, 30))
        #expect(found.first?.end == T.dec(9, 12))
        #expect(found.first?.minutes == 90)
        #expect(found.last?.start == T.dec(9, 13))
        #expect(found.last?.end == T.dec(9, 22))
        #expect(found.last?.minutes == 540)
        for slot in J.entries(outcome, "slots") {
            #expect(Set(slot.keys) == ["start", "end", "minutes"])
        }
        // Jede Zeichenkette der Antwort ist eine Zeit: kein Titel, Ort oder Notiztext.
        for text in J.stringLeaves(in: outcome.content) {
            #expect(T.parse(text) != nil, "keine Zeit")
        }
        expectNoHiddenContent(outcome, "slots")
        for title in W.allTitles {
            #expect(!J.text(of: outcome.content).contains(title))
        }
        #expect(outcome.sourceTags.isSubset(of: F.allowedSources))
    }

    @Test("Freie Fenster nur im angefragten Zeitraum und im Tagesfenster 07:00–22:00")
    func freeSlotsClippedToRangeAndDayWindow() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allow(F.allowedSources, [.readFreeBusy])

        let morning = await freeSlots(world, T.dec(9, 8), T.dec(9, 12), 90)
        #expect(!morning.isError)
        let morningSlots = slots(morning)
        #expect(morningSlots.count == 1)
        #expect(morningSlots.first?.start == T.dec(9, 10, 30))
        #expect(morningSlots.first?.end == T.dec(9, 12))

        // Donnerstag: 07:00–08:00 ist zu kurz; Erinnerungen belegen keine Zeit.
        let thursday = await freeSlots(world, T.dec(10, 5), T.dec(10, 23), 90)
        #expect(!thursday.isError)
        let thursdaySlots = slots(thursday)
        #expect(thursdaySlots.count == 2)
        #expect(thursdaySlots.first?.start == T.dec(10, 9))
        #expect(thursdaySlots.first?.end == T.dec(10, 16))
        #expect(thursdaySlots.first?.minutes == 420)
        #expect(thursdaySlots.last?.start == T.dec(10, 17))
        #expect(thursdaySlots.last?.end == T.dec(10, 22))
        #expect(thursdaySlots.last?.minutes == 300)
    }

    @Test("Freie Fenster: Termine nicht freigegebener Kalender zählen nicht als belegt")
    func freeSlotsIgnoreUnapprovedCalendars() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allow(F.allowedSources.subtracting([F.uni]), [.readFreeBusy])

        let outcome = await freeSlots(world, T.dec(9, 8), T.dec(9, 23, 30), 90)
        #expect(!outcome.isError)
        let found = slots(outcome)
        #expect(found.count == 1)
        #expect(found.first?.start == T.dec(9, 8))
        #expect(found.first?.end == T.dec(9, 22))
        #expect(found.first?.minutes == 840)
        #expect(outcome.sourceTags.isDisjoint(with: [F.uni, F.privat]))
    }

    // MARK: Fall 5 — «Nächste Woche»

    @Test("Nächste Woche: Montag bis Sonntag mit schneidendem mehrtägigem Termin, nichts ausserhalb, ohne Notizen und Ort")
    func agendaNextWeek() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()

        let outcome = await world.call(C.listAgenda, ["from": .string("2026-12-14"), "to": .string("2026-12-20")])
        #expect(!outcome.isError)
        #expect(Set(J.titles(outcome, "events")) == [W.blockWeek, W.mondayMeeting, W.sundayReading, W.hostileEvent, W.aboEvent])
        #expect(J.titles(outcome, "events").count == 5)
        #expect(J.titles(outcome, "tasks") == [W.weekTask])
        let block = try #require(J.entry(outcome, "events", titled: W.blockWeek))
        #expect(J.bool(block["all_day"]) == false)
        #expect(T.parse(J.string(block["end"])).map { $0 > T.dec(14, 0) } == true)
        expectKeys(outcome, top: ["events", "tasks"], list: "events",
                   entry: ["id", "title", "start", "end", "all_day", "calendar", "areas", "work_block"])
        expectKeys(outcome, top: ["events", "tasks"], list: "tasks",
                   entry: ["id", "title", "due", "completed", "areas", "status"])
        expectNoHiddenContent(outcome, "agenda")
        #expect(outcome.sourceTags == [F.uni, F.abo, F.listUni])
    }

    @Test("Agenda: ohne readReminders keine Aufgaben, ohne readEvents keine Termine")
    func agendaRespectsEntityActions() async throws {
        let world = await WP0016World()
        try await world.seedStandard()

        try await world.allow(F.allowedSources, [.readEvents])
        let eventsOnly = await world.call(C.listAgenda, ["from": .string("2026-12-14"), "to": .string("2026-12-20")])
        #expect(!eventsOnly.isError)
        #expect(!J.titles(eventsOnly, "events").isEmpty)
        #expect(J.titles(eventsOnly, "tasks").isEmpty)
        #expect(!J.text(of: eventsOnly.content).contains(W.weekTask))
        #expect(!eventsOnly.sourceTags.contains(F.listUni))

        try await world.allow(F.allowedSources, [.readReminders])
        let tasksOnly = await world.call(C.listAgenda, ["from": .string("2026-12-14"), "to": .string("2026-12-20")])
        #expect(!tasksOnly.isError)
        #expect(J.titles(tasksOnly, "events").isEmpty)
        #expect(J.titles(tasksOnly, "tasks") == [W.weekTask])
        #expect(!J.text(of: tasksOnly.content).contains(W.mondayMeeting))
        #expect(tasksOnly.sourceTags == [F.listUni])
    }

    @Test("Agenda über genau 31 Tage ist zulässig")
    func agendaThirtyOneDaysAllowed() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let outcome = await world.call(C.listAgenda, ["from": .string("2026-12-01"), "to": .string("2026-12-31")])
        #expect(!outcome.isError)
        #expect(J.titles(outcome, "events").contains(W.lecture))
        expectNoHiddenContent(outcome, "agenda31")
    }

    // MARK: Fall 6 — nicht freigegebene Quelle

    @Test("Nicht freigegebene Quelle: fehlt in jeder lesenden Ausgabe")
    func unapprovedSourceAbsentEverywhere() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        let secret = try #require(await world.reminderKey(W.secretTask))
        try await world.assign(secret, to: F.areaDatabases)
        try await world.book(secret, from: T.dec(8, 14), minutes: 20)
        try await world.refresh()
        try await world.allowEverything()

        let calls: [(String, [String: JSONValue])] = [
            (C.listSources, [:]),
            (C.listDeadlines, ["day": .string("2026-12-10")]),
            (C.listDeadlines, ["day": .string("2026-12-16")]),
            (C.listAgenda, ["from": .string("2026-12-07"), "to": .string("2026-12-20")]),
            (C.listTasks, [:]),
            (C.listTasks, ["area": .string(F.areaDatabases.description)]),
            (C.listAreas, [:]),
            (C.timeReport, ["from": .string(T.iso(T.dec(7, 0))), "to": .string(T.iso(T.dec(9, 8)))]),
            (C.findFreeSlots, ["from": .string(T.iso(T.dec(9, 8))), "to": .string(T.iso(T.dec(16, 22))), "min_minutes": .number(30)]),
            (C.getContext, [:]),
        ]
        for (name, arguments) in calls {
            let outcome = await world.call(name, arguments)
            #expect(!outcome.isError, "\(name)")
            expectNoHiddenContent(outcome, name)
        }
    }

    @Test("Ein früher erhaltenes Handle wird nach Entzug der Freigabe zu unknown_id")
    func revokedHandleBecomesUnknown() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()
        let agenda = await world.call(C.listAgenda, ["from": .string("2026-12-14"), "to": .string("2026-12-20")])
        let eventHandle = try #require(J.handle(agenda, "events", titled: W.mondayMeeting))
        let taskHandle = try #require(J.handle(agenda, "tasks", titled: W.weekTask))
        let sources = await world.call(C.listSources)
        let fixHandle = try #require(J.handle(sources, "sources", titled: F.fixTitle))

        try await world.allow(F.allowedSources.subtracting([F.uni, F.listUni]), F.allActions)
        let before = try await world.probe()

        let event = await world.call(C.updateEvent, ["id": .string(eventHandle), "title": .string("Umbenannt")])
        #expect(event.isError)
        #expect(J.errorCode(event) == "unknown_id")
        let task = await world.call(C.updateTask, ["id": .string(taskHandle), "title": .string("Umbenannt")])
        #expect(task.isError)
        #expect(J.errorCode(task) == "unknown_id")
        let move = await world.call(C.moveBlocks, ["moves": .array([.object([
            "id": .string(eventHandle), "start": .string(T.iso(T.dec(14, 12))),
        ])])])
        #expect(move.isError)
        #expect(J.errorCode(move) == "unknown_id")
        let link = await world.call(C.createEvent, [
            "title": .string("Lernblock"), "start": .string(T.iso(T.dec(14, 14))), "end": .string(T.iso(T.dec(14, 15))),
            "calendar_id": .string(fixHandle), "task_ids": .array([.string(taskHandle)]),
        ])
        #expect(link.isError)
        #expect(J.errorCode(link) == "unknown_id")
        for outcome in [event, task, move, link] {
            #expect(!J.text(of: outcome.content).contains(W.mondayMeeting))
            #expect(!J.text(of: outcome.content).contains(W.weekTask))
        }

        #expect(try await world.changes(since: before).nothingChanged)
        #expect(try await world.proposals.pending().isEmpty)
    }

    // MARK: Fall 9 — Kontext

    @Test("maat_get_context: Datum, Zeitzone, Wochenbeginn, sonst nichts")
    func contextWithoutUserData() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()

        let outcome = await world.call(C.getContext)
        #expect(!outcome.isError)
        let content = try #require(J.object(outcome.content))
        #expect(Set(content.keys) == ["now", "today", "time_zone", "week_start"])
        #expect(T.parse(J.string(content["now"])) == T.now)
        #expect(J.string(content["today"]) == "2026-12-09")
        #expect(J.string(content["time_zone"]) == "Europe/Zurich")
        #expect(J.string(content["week_start"]) == "monday")
        #expect(outcome.sourceTags.isEmpty)
        let text = J.text(of: outcome.content)
        for title in W.allTitles {
            #expect(!text.contains(title))
        }
        #expect(!text.contains(F.areaDatabasesName))
    }

    // MARK: Fall 11 — Herkunft

    @Test("Gleiches Ergebnis für Herkunft Chat und MCP bei gleicher Freigabe",
          arguments: [WP0016Catalog.getContext, WP0016Catalog.listSources, WP0016Catalog.listDeadlines,
                      WP0016Catalog.findFreeSlots, WP0016Catalog.listAgenda, WP0016Catalog.listTasks,
                      WP0016Catalog.listAreas, WP0016Catalog.timeReport])
    func sameResultForChatAndMCP(name: String) async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()

        let viaMCP = await world.callRaw(name, C.sampleArguments(name), origin: F.mcpOrigin)
        let viaChat = await world.callRaw(name, C.sampleArguments(name), origin: F.chatOrigin)
        #expect(!viaMCP.isError)
        #expect(viaChat.content == viaMCP.content)
        #expect(viaChat.isError == viaMCP.isError)
        #expect(viaChat.sourceTags == viaMCP.sourceTags)
    }

    // MARK: Quellen, Bereiche, Aufgaben, Zeit

    @Test("maat_list_sources: nur freigegebene Quellen, mit eigenem Handle, Typ und Schreibbarkeit")
    func listSources() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allowEverything()

        let outcome = await world.call(C.listSources)
        #expect(!outcome.isError)
        let sources = J.entries(outcome, "sources")
        #expect(Set(sources.compactMap { J.string($0["title"]) }) == [F.uniTitle, F.fixTitle, F.aboTitle, F.listUniTitle, F.listROTitle])
        #expect(sources.count == 5)
        let types = Dictionary(uniqueKeysWithValues: sources.compactMap { source -> (String, String)? in
            guard let title = J.string(source["title"]), let type = J.string(source["type"]) else { return nil }
            return (title, type)
        })
        #expect(types[F.uniTitle] == "calendar")
        #expect(types[F.listUniTitle] == "list")
        #expect(J.bool(J.entry(outcome, "sources", titled: F.aboTitle)?["writable"]) == false)
        #expect(J.bool(J.entry(outcome, "sources", titled: F.listROTitle)?["writable"]) == false)
        #expect(J.bool(J.entry(outcome, "sources", titled: F.uniTitle)?["writable"]) == true)
        let handles = sources.compactMap { J.string($0["id"]) }
        #expect(handles.count == 5)
        #expect(Set(handles).count == 5)
        #expect(Set(handles).isDisjoint(with: F.allSources))
        expectKeys(outcome, top: ["sources"], list: "sources", entry: ["id", "title", "type", "writable"])
        expectNoHiddenContent(outcome, "sources")
    }

    @Test("maat_list_sources: readEvents zeigt nur Kalender, readReminders nur Listen")
    func listSourcesByAction() async throws {
        let world = await WP0016World()
        try await world.allow(F.allowedSources, [.readEvents])
        let calendars = await world.call(C.listSources)
        #expect(Set(J.titles(calendars, "sources")) == [F.uniTitle, F.fixTitle, F.aboTitle])

        try await world.allow(F.allowedSources, [.readReminders])
        let lists = await world.call(C.listSources)
        #expect(Set(J.titles(lists, "sources")) == [F.listUniTitle, F.listROTitle])
    }

    @Test("maat_list_areas: Bereiche mit maat-ID und Name")
    func listAreas() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        try await world.allow(F.allowedSources, [.readAreas])

        let outcome = await world.call(C.listAreas)
        #expect(!outcome.isError)
        let areas = J.entries(outcome, "areas")
        #expect(areas.count == 2)
        let byName = Dictionary(uniqueKeysWithValues: areas.compactMap { area -> (String, UUID)? in
            guard let name = J.string(area["name"]), let id = J.uuid(area["id"]) else { return nil }
            return (name, id)
        })
        #expect(byName[F.areaDatabasesName] == F.areaDatabases.raw)
        #expect(byName[F.areaHaushaltName] == F.areaHaushalt.raw)
        expectKeys(outcome, top: ["areas"], list: "areas", entry: ["id", "name"])
    }

    @Test("maat_list_tasks: nur freigegebene Listen, Filter nach Bereich und Status, keine Inhalte nicht freigegebener Voraussetzungen")
    func listTasks() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        let report = try #require(await world.reminderKey(W.report))
        let secret = try #require(await world.reminderKey(W.secretTask))
        let friday = try #require(await world.reminderKey(W.fridayTask))
        try await world.assign(report, to: F.areaDatabases)
        try await world.assign(secret, to: F.areaDatabases)
        let fridayRecord = try await world.record(friday)
        let secretRecord = try await world.record(secret)
        try await world.store.apply([.upsert(Dependency(
            id: world.ids.next(), blockedItemID: fridayRecord.id, prerequisiteItemID: secretRecord.id
        ))])
        try await world.refresh()
        try await world.allow(F.allowedSources, [.readReminders])

        let all = await world.call(C.listTasks)
        #expect(!all.isError)
        let titles = Set(J.titles(all, "tasks"))
        #expect(titles.isSuperset(of: [W.sheet, W.report, W.fridayTask, W.sharedTask]))
        #expect(titles.isDisjoint(with: [W.secretTask, W.secretWeekTask]))
        expectKeys(all, top: ["tasks"], list: "tasks",
                   entry: ["id", "title", "due", "completed", "areas", "status", "blocked_by"])
        for task in J.entries(all, "tasks") {
            if let status = J.string(task["status"]) {
                #expect(["open", "in_progress", "blocked", "done"].contains(status))
            }
        }
        expectNoHiddenContent(all, "tasks")

        let area = await world.call(C.listTasks, ["area": .string(F.areaDatabases.description)])
        #expect(!area.isError)
        #expect(J.titles(area, "tasks") == [W.report])

        let done = await world.call(C.listTasks, ["status": .string("done")])
        #expect(!done.isError)
        #expect(J.titles(done, "tasks").contains(W.doneTask))
        #expect(!J.titles(done, "tasks").contains(W.sheet))
        expectNoHiddenContent(done, "done")

        let early = await world.call(C.listTasks, ["due_before": .string("2026-12-12")])
        #expect(!early.isError)
        #expect(J.titles(early, "tasks").contains(W.sheet))
        #expect(!J.titles(early, "tasks").contains(W.laterTask))
        expectNoHiddenContent(early, "due_before")
    }

    @Test("maat_get_time_report: Minuten je freigegebener Aufgabe und Bereich, nichts aus nicht freigegebenen Listen")
    func timeReport() async throws {
        let world = await WP0016World()
        try await world.seedStandard()
        let sheet = try #require(await world.reminderKey(W.sheet))
        let secret = try #require(await world.reminderKey(W.secretTask))
        try await world.assign(sheet, to: F.areaDatabases)
        try await world.book(sheet, from: T.dec(8, 10), minutes: 35)
        try await world.book(secret, from: T.dec(8, 14), minutes: 20)
        try await world.refresh()
        try await world.allow(F.allowedSources, [.readTime])

        let outcome = await world.call(C.timeReport, [
            "from": .string(T.iso(T.dec(7, 0))), "to": .string(T.iso(T.dec(9, 8))),
        ])
        #expect(!outcome.isError)
        #expect(J.titles(outcome, "tasks") == [W.sheet])
        #expect(J.number(J.entry(outcome, "tasks", titled: W.sheet)?["minutes"]) == 35)
        let areas = J.entries(outcome, "areas")
        let databases = areas.first { J.string($0["name"]) == F.areaDatabasesName }
        #expect(J.number(databases?["minutes"]) == 35)
        expectKeys(outcome, top: ["tasks", "areas", "total_minutes"], list: "tasks", entry: ["id", "title", "minutes"])
        expectKeys(outcome, top: ["tasks", "areas", "total_minutes"], list: "areas", entry: ["name", "minutes"])
        expectNoHiddenContent(outcome, "time")
    }
}
