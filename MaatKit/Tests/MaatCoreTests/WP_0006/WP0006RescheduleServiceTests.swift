import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0006 — `RescheduleService`: `plan` schreibt nichts; `apply` schreibt nur ausgewählte Vorschläge,
/// je frisch gelesen, nur Beginn und Ende mit `.thisOccurrence`, höchstens einmal, nie einen veralteten Eintrag.
/// Belege: `writeCount()`, der gespeicherte Bestand und die beim Port angekommenen `updateEvent`-Aufrufe.
@Suite("WP_0006 RescheduleService")
struct WP0006RescheduleServiceTests {
    private typealias T = WP0006Time
    private typealias S = WP0006ServiceWorld

    // MARK: 18 plan allein ändert nichts

    @Test("plan allein schreibt nichts (writeCount 0, Bestand unverändert)")
    func planDoesNotWrite() async throws {
        let world = await S()
        let block = await world.add("Übung 3", T.dec(9, 9), T.dec(9, 10), notes: "Aufgaben 1 bis 4")
        _ = await world.add("Lerngruppe", T.dec(8, 14), T.dec(8, 15))
        let before = await world.apple.storedEvents()

        let plan = try await world.service.plan(MoveRequest(moves: [
            BlockMove(item: .apple(block.key), newStart: T.dec(8, 14, 30)),
        ]))

        #expect(plan.changes.count == 2)
        #expect(await world.apple.writeCount() == 0)
        #expect(await world.spy.updates().isEmpty)
        #expect(await world.spy.otherWrites() == 0)
        #expect(await world.apple.storedEvents() == before)
    }

    // MARK: 17 Teilauswahl

    @Test("plan und apply mit Teilauswahl: nur der gewählte Termin verschoben, Notizen und Kalender unverändert")
    func planThenApplySelection() async throws {
        let world = await S()
        let block = await world.add(
            "Übung 3", T.dec(9, 9), T.dec(9, 10), location: "Raum 12", notes: "Aufgaben 1 bis 4"
        )
        let group = await world.add("Lerngruppe", T.dec(8, 14), T.dec(8, 15), notes: "Kapitel 5")

        let plan = try await world.service.plan(MoveRequest(moves: [
            BlockMove(item: .apple(block.key), newStart: T.dec(8, 14, 30)),
        ]))
        let requested = try #require(plan.changes.first { $0.item == .apple(block.key) })
        let displaced = try #require(plan.changes.first { $0.item == .apple(group.key) })
        #expect(requested.new == T.span(T.dec(8, 14, 30), T.dec(8, 15, 30)))
        #expect(displaced.cause == .displaced(byTitle: "Übung 3"))

        let result = try await world.service.apply(plan, selected: [requested.id])

        #expect(result.applied == [requested.id])
        #expect(result.failed.isEmpty)
        #expect(await world.apple.writeCount() == 1)
        #expect(await world.spy.otherWrites() == 0)
        #expect(await world.spy.updates() == [
            WP0006UpdateCall(key: block.key, patch: S.startEndPatch(requested.new), span: .thisOccurrence),
        ])

        let movedBlock = try #require(await world.stored(block))
        #expect(movedBlock.start == T.dec(8, 14, 30))
        #expect(movedBlock.end == T.dec(8, 15, 30))
        #expect(movedBlock.title == "Übung 3")
        #expect(movedBlock.notes == "Aufgaben 1 bis 4")
        #expect(movedBlock.location == "Raum 12")
        #expect(movedBlock.key.calendarID == WP0006World.planCalendar.id)

        let untouched = try #require(await world.stored(group))
        #expect(untouched == group)
    }

    @Test("apply: nur ausgewählte, in Planreihenfolge, je nur Beginn und Ende mit .thisOccurrence")
    func applyOnlySelectedInPlanOrder() async throws {
        let world = await S()
        let a = await world.add("Übung 3", T.dec(9, 9), T.dec(9, 10), notes: "Notiz A")
        let b = await world.add("Lerngruppe", T.dec(9, 11), T.dec(9, 12), notes: "Notiz B")
        let c = await world.add("Lesen Kapitel 2", T.dec(9, 14), T.dec(9, 15), notes: "Notiz C")
        let ids = SequentialIDGenerator()
        let pa = S.proposal(ids.next(), a, to: T.dec(8, 10), T.dec(8, 11))
        let pb = S.proposal(ids.next(), b, to: T.dec(8, 12), T.dec(8, 13), cause: .displaced(byTitle: "Übung 3"))
        let pc = S.proposal(ids.next(), c, to: T.dec(8, 16), T.dec(8, 17))
        let plan = S.handPlan([pa, pb, pc])

        let result = try await world.service.apply(plan, selected: [pc.id, pa.id])

        #expect(Set(result.applied) == [pa.id, pc.id])
        #expect(result.applied.count == 2)
        #expect(result.failed.isEmpty)
        #expect(await world.apple.writeCount() == 2)
        #expect(await world.spy.otherWrites() == 0)
        #expect(await world.spy.updates() == [
            WP0006UpdateCall(key: a.key, patch: S.startEndPatch(pa.new), span: .thisOccurrence),
            WP0006UpdateCall(key: c.key, patch: S.startEndPatch(pc.new), span: .thisOccurrence),
        ])

        let storedA = try #require(await world.stored(a))
        #expect(DateInterval(start: storedA.start, end: storedA.end) == pa.new)
        #expect(storedA.notes == "Notiz A")
        #expect(storedA.title == "Übung 3")
        let storedC = try #require(await world.stored(c))
        #expect(DateInterval(start: storedC.start, end: storedC.end) == pc.new)
        #expect(storedC.notes == "Notiz C")
        let untouchedB = await world.stored(b)
        #expect(untouchedB == b)
    }

    @Test("apply ohne Auswahl oder mit fremder ID schreibt nichts")
    func applyWithoutSelectionWritesNothing() async throws {
        let world = await S()
        let a = await world.add("Übung 3", T.dec(9, 9), T.dec(9, 10))
        let plan = S.handPlan([S.proposal(SequentialIDGenerator().next(), a, to: T.dec(8, 10), T.dec(8, 11))])
        let before = await world.apple.storedEvents()

        let empty = try await world.service.apply(plan, selected: [])
        #expect(empty.applied.isEmpty)
        #expect(empty.failed.isEmpty)

        let foreign = try await world.service.apply(plan, selected: [MaatID()])
        #expect(foreign.applied.isEmpty)

        #expect(await world.apple.writeCount() == 0)
        #expect(await world.spy.updates().isEmpty)
        #expect(await world.apple.storedEvents() == before)
    }

    // MARK: 19 Veraltete Einträge

    @Test("apply: seit dem Plan verschobener Termin → stale und nicht geschrieben, die übrigen ausgeführt")
    func staleEntryIsSkipped() async throws {
        let world = await S()
        let a = await world.add("Übung 3", T.dec(9, 9), T.dec(9, 10))
        let b = await world.add("Lerngruppe", T.dec(9, 11), T.dec(9, 12))
        let ids = SequentialIDGenerator()
        let pa = S.proposal(ids.next(), a, to: T.dec(8, 10), T.dec(8, 11))
        let pb = S.proposal(ids.next(), b, to: T.dec(8, 12), T.dec(8, 13))
        let plan = S.handPlan([pa, pb])

        var external = EventPatch()
        external.start = .set(T.dec(9, 16))
        external.end = .set(T.dec(9, 17))
        await world.apple.externalUpdateEvent(b.key, external, span: .thisOccurrence)

        let result = try await world.service.apply(plan, selected: [pa.id, pb.id])

        #expect(result.applied == [pa.id])
        #expect(S.isStale(result.failed[pb.id]))
        #expect(result.failed.count == 1)
        #expect(await world.apple.writeCount() == 1)
        #expect(await world.spy.updates().map(\.key) == [a.key])
        let storedB = try #require(await world.stored(b))
        #expect(storedB.start == T.dec(9, 16))
        #expect(storedB.end == T.dec(9, 17))
        let storedA = try #require(await world.stored(a))
        #expect(storedA.start == T.dec(8, 10))
    }

    @Test("apply: auch ein nur im Ende veränderter Termin gilt als veraltet")
    func staleByEndOnly() async throws {
        let world = await S()
        let b = await world.add("Lerngruppe", T.dec(9, 11), T.dec(9, 12))
        let pb = S.proposal(SequentialIDGenerator().next(), b, to: T.dec(8, 12), T.dec(8, 13))

        var external = EventPatch()
        external.end = .set(T.dec(9, 12, 30))
        await world.apple.externalUpdateEvent(b.key, external, span: .thisOccurrence)

        let result = try await world.service.apply(S.handPlan([pb]), selected: [pb.id])

        #expect(result.applied.isEmpty)
        #expect(S.isStale(result.failed[pb.id]))
        #expect(await world.apple.writeCount() == 0)
        #expect(await world.spy.updates().isEmpty)
        let storedB = try #require(await world.stored(b))
        #expect(storedB.start == T.dec(9, 11))
        #expect(storedB.end == T.dec(9, 12, 30))
    }

    @Test("apply: seit dem Plan gelöschter Termin steht in failed, nichts wird geschrieben")
    func deletedSincePlan() async throws {
        let world = await S()
        let b = await world.add("Lerngruppe", T.dec(9, 11), T.dec(9, 12))
        let pb = S.proposal(SequentialIDGenerator().next(), b, to: T.dec(8, 12), T.dec(8, 13))
        await world.apple.externalDelete(b.key)

        let result = try await world.service.apply(S.handPlan([pb]), selected: [pb.id])

        #expect(result.applied.isEmpty)
        #expect(result.failed[pb.id] != nil)
        #expect(await world.apple.writeCount() == 0)
        #expect(await world.apple.storedEvents().isEmpty)
    }

    // MARK: 20 Fehler einzelner Einträge

    @Test("Speicherfehler bei einem Eintrag: steht in failed, die übrigen sind ausgeführt")
    func saveErrorForOneEntry() async throws {
        let world = await S()
        let a = await world.add("Übung 3", T.dec(9, 9), T.dec(9, 10))
        let b = await world.add("Lerngruppe", T.dec(9, 11), T.dec(9, 12))
        let ids = SequentialIDGenerator()
        let pa = S.proposal(ids.next(), a, to: T.dec(8, 10), T.dec(8, 11))
        let pb = S.proposal(ids.next(), b, to: T.dec(8, 12), T.dec(8, 13))
        await world.apple.setNextSaveError("Speichern abgelehnt")

        let result = try await world.service.apply(S.handPlan([pa, pb]), selected: [pa.id, pb.id])

        #expect(result.applied == [pb.id])
        #expect(S.isSaveFailed(result.failed[pa.id]))
        #expect(result.failed.count == 1)
        #expect(await world.apple.writeCount() == 1)
        let untouchedA = await world.stored(a)
        #expect(untouchedA == a)
        let storedB = try #require(await world.stored(b))
        #expect(DateInterval(start: storedB.start, end: storedB.end) == pb.new)
    }

    @Test("Vorschlag für einen schreibgeschützten Termin scheitert einzeln, die übrigen sind ausgeführt")
    func readOnlyProposalFailsAlone() async throws {
        let world = await S()
        let feed = await world.add("Vortrag", T.dec(9, 9), T.dec(9, 10), calendar: WP0006World.readOnlyCalendar)
        let a = await world.add("Übung 3", T.dec(9, 11), T.dec(9, 12))
        let ids = SequentialIDGenerator()
        let pFeed = S.proposal(ids.next(), feed, to: T.dec(8, 10), T.dec(8, 11))
        let pa = S.proposal(ids.next(), a, to: T.dec(8, 12), T.dec(8, 13))

        let result = try await world.service.apply(S.handPlan([pFeed, pa]), selected: [pFeed.id, pa.id])

        #expect(result.applied == [pa.id])
        #expect(result.failed[pFeed.id] != nil)
        #expect(await world.apple.writeCount() == 1)
        let untouchedFeed = await world.stored(feed)
        #expect(untouchedFeed == feed)
        let storedA = try #require(await world.stored(a))
        #expect(DateInterval(start: storedA.start, end: storedA.end) == pa.new)
    }

    // MARK: 21 Zweites apply

    @Test("Zweites apply desselben Plans verschiebt nichts erneut")
    func secondApplyMovesNothing() async throws {
        let world = await S()
        let a = await world.add("Übung 3", T.dec(9, 9), T.dec(9, 10))
        let b = await world.add("Lerngruppe", T.dec(9, 11), T.dec(9, 12))
        let ids = SequentialIDGenerator()
        let pa = S.proposal(ids.next(), a, to: T.dec(8, 10), T.dec(8, 11))
        let pb = S.proposal(ids.next(), b, to: T.dec(8, 12), T.dec(8, 13))
        let plan = S.handPlan([pa, pb])

        let first = try await world.service.apply(plan, selected: [pa.id, pb.id])
        #expect(Set(first.applied) == [pa.id, pb.id])
        #expect(await world.apple.writeCount() == 2)
        let afterFirst = await world.apple.storedEvents()

        _ = try await world.service.apply(plan, selected: [pa.id, pb.id])

        #expect(await world.apple.writeCount() == 2)
        #expect(await world.spy.updates().count == 2)
        #expect(await world.apple.storedEvents() == afterFirst)
    }

    // MARK: 22 Serieninstanz

    @Test("Serieninstanz: verschoben wird nur dieses Vorkommen")
    func seriesOccurrenceOnly() async throws {
        let world = await S()
        let weekly = RecurrenceRule(frequency: .weekly, interval: 1)
        let master = await world.add("Lerngruppe", T.dec(7, 18), T.dec(7, 19), recurrence: weekly)
        let occurrences = try await world.apple.events(
            in: DateInterval(start: T.dec(14, 0), end: T.dec(15, 0)), calendarIDs: nil
        )
        let occurrence = try #require(occurrences.first)
        #expect(occurrence.start == T.dec(14, 18))
        #expect(occurrence.key.occurrenceDate == T.dec(14, 18))

        let proposal = S.proposal(SequentialIDGenerator().next(), occurrence, to: T.dec(14, 20), T.dec(14, 21))
        let result = try await world.service.apply(S.handPlan([proposal]), selected: [proposal.id])

        #expect(result.applied == [proposal.id])
        #expect(result.failed.isEmpty)
        #expect(await world.apple.writeCount() == 1)
        #expect(await world.spy.updates() == [
            WP0006UpdateCall(key: occurrence.key, patch: S.startEndPatch(proposal.new), span: .thisOccurrence),
        ])

        let after = try await world.apple.events(
            in: DateInterval(start: T.dec(7, 0), end: T.dec(22, 0)), calendarIDs: nil
        )
        let byOccurrence = Dictionary(after.compactMap { event in
            event.key.occurrenceDate.map { ($0, event) }
        }, uniquingKeysWith: { first, _ in first })
        #expect(byOccurrence[T.dec(7, 18)]?.start == T.dec(7, 18))
        #expect(byOccurrence[T.dec(14, 18)]?.start == T.dec(14, 20))
        #expect(byOccurrence[T.dec(14, 18)]?.end == T.dec(14, 21))
        #expect(byOccurrence[T.dec(21, 18)]?.start == T.dec(21, 18))

        let storedMaster = try #require(await world.stored(master))
        #expect(storedMaster.start == T.dec(7, 18))
        #expect(storedMaster.recurrence == weekly)
    }
}
