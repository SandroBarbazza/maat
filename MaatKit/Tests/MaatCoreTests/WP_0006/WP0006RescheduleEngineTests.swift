import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0006 — `RescheduleEngine.plan` (rein): Ziel, feste und schreibgeschützte Kalender, Verdrängung,
/// Gruppen, ganztägige Termine, Tagesfenster, `earliest`, kein Fenster.
/// «Jetzt» ist, wo nicht anders genannt, Montag 7.12.2026 06:00; Zieltag Dienstag 8.12.2026.
/// Erwartete Fenster von Hand nach L17/L35 und WP_0006 «Umfang» 1–2 berechnet.
@Suite("WP_0006 RescheduleEngine")
struct WP0006RescheduleEngineTests {
    private typealias T = WP0006Time
    private typealias W = WP0006World

    /// Zu verschiebender Block, bisher Mittwoch 09:00–10:00.
    private static let block = W.event("uebung3", "Übung 3", T.dec(9, 9), T.dec(9, 10), workBlock: true)

    private static func move(_ item: PlanItem, to start: Date, end: Date? = nil) -> BlockMove {
        BlockMove(item: item.id, newStart: start, newEnd: end)
    }

    // MARK: 1 Freies Ziel

    @Test("Freies Ziel: genau eine Änderung requested am Wunschzeitpunkt, keine Konflikte")
    func freeTarget() throws {
        let ids = WP0006RecordingIDs()
        let request = [Self.move(Self.block, to: T.dec(8, 14))]
        let plan = W.plan(request, items: [Self.block], ids: ids)

        #expect(plan.request == MoveRequest(moves: request))
        #expect(plan.conflicts.isEmpty)
        #expect(plan.changes.count == 1)
        let change = try #require(plan.changes.first)
        #expect(change.item == Self.block.id)
        #expect(change.title == "Übung 3")
        #expect(change.old == T.span(T.dec(9, 9), T.dec(9, 10)))
        #expect(change.new == T.span(T.dec(8, 14), T.dec(8, 15)))
        #expect(change.cause == .requested)
        #expect(change.warnings.isEmpty)
        #expect(ids.all().contains(change.id))
    }

    @Test("Ziel mit ausdrücklichem Ende übernimmt dieses Ende")
    func explicitEnd() throws {
        let plan = W.plan([Self.move(Self.block, to: T.dec(8, 14), end: T.dec(8, 14, 45))], items: [Self.block])
        #expect(plan.conflicts.isEmpty)
        let change = try #require(plan.changes.first)
        #expect(plan.changes.count == 1)
        #expect(change.new == T.span(T.dec(8, 14), T.dec(8, 14, 45)))
        #expect(change.cause == .requested)
    }

    // MARK: 2, 3 Fester und schreibgeschützter Kalender (P5)

    @Test("P5: Ziel in festem Termin → overlap(isFixed: true), Vorschlag im nächsten freien Fenster")
    func fixedCalendarOverlap() throws {
        let lecture = W.event("vorlesung", "Vorlesung", T.dec(8, 14), T.dec(8, 15), calendar: W.fixedCalendar)
        let plan = W.plan([Self.move(Self.block, to: T.dec(8, 14, 30))], items: [Self.block, lecture])

        #expect(plan.conflicts == [.overlap(title: "Vorlesung", interval: T.span(T.dec(8, 14), T.dec(8, 15)), isFixed: true)])
        #expect(W.changes(for: lecture, in: plan).isEmpty)
        #expect(plan.changes.count == 1)
        let change = try #require(W.changes(for: Self.block, in: plan).first)
        // 15:10 (Abstand 40, Luft 10) vor 15:00 (30 + 30 Strafe) und 12:50 (100).
        #expect(change.new == T.span(T.dec(8, 15, 10), T.dec(8, 16, 10)))
        #expect(change.old == T.span(T.dec(9, 9), T.dec(9, 10)))
        #expect(change.cause == .requested)
        #expect(change.warnings.isEmpty)
    }

    @Test("Schreibgeschützter Kalender wirkt wie fix")
    func readOnlyCalendarActsFixed() throws {
        let feed = W.event("abo-vortrag", "Vortrag", T.dec(8, 14), T.dec(8, 15), calendar: W.readOnlyCalendar)
        let plan = W.plan([Self.move(Self.block, to: T.dec(8, 14, 30))], items: [Self.block, feed])

        #expect(plan.conflicts == [.overlap(title: "Vortrag", interval: T.span(T.dec(8, 14), T.dec(8, 15)), isFixed: true)])
        #expect(W.changes(for: feed, in: plan).isEmpty)
        #expect(plan.changes.count == 1)
        let change = try #require(W.changes(for: Self.block, in: plan).first)
        #expect(change.new == T.span(T.dec(8, 15, 10), T.dec(8, 16, 10)))
        #expect(change.cause == .requested)
    }

    @Test("Angefragter Eintrag schreibgeschützt: Conflict.readOnly, keine Änderung, nichts verdrängt")
    func requestedReadOnly() {
        let feed = W.event("abo-termin", "Abo-Termin", T.dec(8, 9), T.dec(8, 10), calendar: W.readOnlyCalendar)
        let group = W.event("lerngruppe", "Lerngruppe", T.dec(8, 14), T.dec(8, 15))
        let plan = W.plan([Self.move(feed, to: T.dec(8, 14))], items: [feed, group])

        #expect(plan.changes.isEmpty)
        #expect(plan.conflicts.contains(.readOnly(title: "Abo-Termin")))
        #expect(W.overlapConflicts(plan).isEmpty)
    }

    // MARK: 4 Kette mit Verdrängung

    @Test("Ziel auf beweglichem Block: angefragt und verdrängt, je mit bisherigem und neuem Zeitpunkt")
    func displacementChain() throws {
        let group = W.event("lerngruppe", "Lerngruppe", T.dec(8, 14), T.dec(8, 15))
        let plan = W.plan([Self.move(Self.block, to: T.dec(8, 14, 30))], items: [Self.block, group])

        #expect(plan.changes.count == 2)
        let requested = try #require(W.changes(for: Self.block, in: plan).first)
        #expect(requested.cause == .requested)
        #expect(requested.old == T.span(T.dec(9, 9), T.dec(9, 10)))
        #expect(requested.new == T.span(T.dec(8, 14, 30), T.dec(8, 15, 30)))

        let displaced = try #require(W.changes(for: group, in: plan).first)
        #expect(displaced.title == "Lerngruppe")
        #expect(displaced.cause == .displaced(byTitle: "Übung 3"))
        #expect(displaced.old == T.span(T.dec(8, 14), T.dec(8, 15)))
        // Bezug 14:00 (bisheriger Beginn); belegt 14:30–15:30: 13:20 (40) vor 13:30 (30 + 30).
        #expect(displaced.new == T.span(T.dec(8, 13, 20), T.dec(8, 14, 20)))

        #expect(plan.conflicts == [.overlap(title: "Lerngruppe", interval: T.span(T.dec(8, 14), T.dec(8, 15)), isFixed: false)])
        #expect(requested.id != displaced.id)
    }

    @Test("Verdrängte in Reihenfolge ihres bisherigen Beginns; gesetzte Vorschläge zählen als belegt")
    func displacedOrderAndPlacedCountAsBusy() throws {
        let lecture = W.event("vorlesung", "Vorlesung", T.dec(8, 15), T.dec(8, 18), calendar: W.fixedCalendar)
        let group = W.event("lerngruppe", "Lerngruppe", T.dec(8, 14), T.dec(8, 15))
        let reading = W.event("lesen", "Lesen Kapitel 2", T.dec(8, 14, 10), T.dec(8, 15, 10))
        let plan = W.plan([Self.move(Self.block, to: T.dec(8, 14))], items: [reading, Self.block, lecture, group])

        #expect(plan.changes.count == 3)
        #expect(W.changes(for: lecture, in: plan).isEmpty)
        let requested = try #require(W.changes(for: Self.block, in: plan).first)
        #expect(requested.new == T.span(T.dec(8, 14), T.dec(8, 15)))
        #expect(requested.cause == .requested)

        // Zuerst «Lerngruppe» (bisher 14:00): 12:50 (70).
        let first = try #require(W.changes(for: group, in: plan).first)
        #expect(first.cause == .displaced(byTitle: "Übung 3"))
        #expect(first.new == T.span(T.dec(8, 12, 50), T.dec(8, 13, 50)))
        // Dann «Lesen Kapitel 2» (bisher 14:10): 12:50 ist belegt, also 11:40 (150) vor 18:10 (240).
        let second = try #require(W.changes(for: reading, in: plan).first)
        #expect(second.cause == .displaced(byTitle: "Übung 3"))
        #expect(second.old == T.span(T.dec(8, 14, 10), T.dec(8, 15, 10)))
        #expect(second.new == T.span(T.dec(8, 11, 40), T.dec(8, 12, 40)))

        #expect(plan.conflicts.count == 2)
        #expect(plan.conflicts.contains(.overlap(title: "Lerngruppe", interval: T.span(T.dec(8, 14), T.dec(8, 15)), isFixed: false)))
        #expect(plan.conflicts.contains(.overlap(
            title: "Lesen Kapitel 2", interval: T.span(T.dec(8, 14, 10), T.dec(8, 15, 10)), isFixed: false
        )))
    }

    @Test("Feste Termine werden nie verdrängt, auch wenn das Ziel sie nur berührt")
    func touchingFixedIsNoOverlap() throws {
        let lecture = W.event("vorlesung", "Vorlesung", T.dec(8, 14), T.dec(8, 15), calendar: W.fixedCalendar)
        let plan = W.plan([Self.move(Self.block, to: T.dec(8, 15))], items: [Self.block, lecture])

        #expect(plan.conflicts.isEmpty)
        #expect(plan.changes.count == 1)
        let change = try #require(W.changes(for: Self.block, in: plan).first)
        #expect(change.new == T.span(T.dec(8, 15), T.dec(8, 16)))
        #expect(change.warnings == [.tightTransition(neighborTitle: "Vorlesung", gapMinutes: 0)])
    }

    // MARK: 5 Gruppe

    @Test("Gruppe: zwei angefragte Blöcke in Reihenfolge; ein angefragter Block wird nicht verdrängt")
    func groupInOrder() throws {
        let first = W.event("uebung3", "Übung 3", T.dec(8, 9), T.dec(8, 10), workBlock: true)
        let second = W.event("lesen", "Lesen Kapitel 2", T.dec(8, 11), T.dec(8, 12), workBlock: true)
        let plan = W.plan(
            [Self.move(first, to: T.dec(8, 14)), Self.move(second, to: T.dec(8, 9, 30))],
            items: [first, second]
        )

        #expect(plan.changes.count == 2)
        let a = try #require(W.changes(for: first, in: plan).first)
        let b = try #require(W.changes(for: second, in: plan).first)
        #expect(a.cause == .requested)
        #expect(b.cause == .requested)
        #expect(a.new == T.span(T.dec(8, 14), T.dec(8, 15)))
        #expect(b.new == T.span(T.dec(8, 9, 30), T.dec(8, 10, 30)))
        #expect(!W.overlaps(a.new, b.new))
        #expect(W.overlapConflicts(plan).isEmpty)
    }

    @Test("Gruppe mit sich überschneidenden Wünschen: beide gesetzt, ohne Überschneidung")
    func groupWithOverlappingWishes() throws {
        let first = Self.block
        let second = W.event("lesen", "Lesen Kapitel 2", T.dec(9, 11), T.dec(9, 12), workBlock: true)
        let plan = W.plan(
            [Self.move(first, to: T.dec(8, 14)), Self.move(second, to: T.dec(8, 14, 30))],
            items: [first, second]
        )

        #expect(plan.changes.count == 2)
        let a = try #require(W.changes(for: first, in: plan).first)
        let b = try #require(W.changes(for: second, in: plan).first)
        #expect(a.cause == .requested)
        #expect(a.new == T.span(T.dec(8, 14), T.dec(8, 15)))
        #expect(b.cause == .requested)
        #expect(b.new.duration == T.minutes(60))
        #expect(!W.overlaps(a.new, b.new))
        #expect(b.new.start >= W.defaultNow)
        #expect(T.localMinuteOfDay(b.new.start) >= 7 * 60 && T.localMinuteOfDay(b.new.end) <= 22 * 60)
    }

    // MARK: 6 Ganztägig

    @Test("Ganztägige Termine belegen keine Zeit")
    func allDayDoesNotOccupy() throws {
        let fixedAllDay = W.event(
            "projekttag", "Projekttag", T.dec(8, 0), T.dec(9, 0), calendar: W.fixedCalendar, allDay: true
        )
        let movableAllDay = W.event("ausflug", "Ausflug", T.dec(8, 0), T.dec(9, 0), allDay: true)
        let plan = W.plan([Self.move(Self.block, to: T.dec(8, 14))], items: [Self.block, fixedAllDay, movableAllDay])

        #expect(plan.conflicts.isEmpty)
        #expect(plan.changes.count == 1)
        let change = try #require(W.changes(for: Self.block, in: plan).first)
        #expect(change.new == T.span(T.dec(8, 14), T.dec(8, 15)))
        #expect(change.warnings.isEmpty)
    }

    // MARK: 7, 8 Nähe und Übergangszeit (P8)

    @Test("P8: knappes Fenster am festen Termin verliert gegen nahes Fenster mit zehn Minuten Luft")
    func tightWindowLoses() throws {
        let lecture = W.event("vorlesung", "Vorlesung", T.dec(8, 10), T.dec(8, 11, 30), calendar: W.fixedCalendar)
        let plan = W.plan([Self.move(Self.block, to: T.dec(8, 11))], items: [Self.block, lecture])

        #expect(plan.conflicts == [.overlap(title: "Vorlesung", interval: T.span(T.dec(8, 10), T.dec(8, 11, 30)), isFixed: true)])
        let change = try #require(W.changes(for: Self.block, in: plan).first)
        #expect(change.new == T.span(T.dec(8, 11, 40), T.dec(8, 12, 40)))
        #expect(change.warnings.isEmpty)
    }

    @Test("P8: gibt es nur das knappe Fenster, wird es vorgeschlagen und nennt Nachbar und Abstand")
    func onlyTightWindowIsProposed() throws {
        let block = W.event("uebung3", "Übung 3", T.dec(22, 9), T.dec(22, 10), workBlock: true)
        let lecture = W.event("vorlesung", "Vorlesung", T.dec(1, 0), T.dec(8, 11), calendar: W.fixedCalendar)
        let seminar = W.event("seminar", "Seminar", T.dec(8, 12, 15), T.dec(20, 0), calendar: W.fixedCalendar)
        let plan = W.plan([Self.move(block, to: T.dec(8, 10))], items: [block, lecture, seminar])

        #expect(plan.conflicts.contains(.overlap(title: "Vorlesung", interval: T.span(T.dec(1, 0), T.dec(8, 11)), isFixed: true)))
        #expect(plan.changes.count == 1)
        let change = try #require(W.changes(for: block, in: plan).first)
        #expect(change.new == T.span(T.dec(8, 11), T.dec(8, 12)))
        #expect(change.cause == .requested)
        #expect(change.warnings == [.tightTransition(neighborTitle: "Vorlesung", gapMinutes: 0)])
    }

    @Test("Wunsch mit knappem beweglichem Nachbarn: gesetzt wie gewünscht, Hinweis, nichts verdrängt")
    func tightMovableNeighbor() throws {
        let group = W.event("lerngruppe", "Lerngruppe", T.dec(8, 14), T.dec(8, 15))
        let plan = W.plan([Self.move(Self.block, to: T.dec(8, 15, 5))], items: [Self.block, group])

        #expect(plan.conflicts.isEmpty)
        #expect(plan.changes.count == 1)
        let change = try #require(W.changes(for: Self.block, in: plan).first)
        #expect(change.new == T.span(T.dec(8, 15, 5), T.dec(8, 16, 5)))
        #expect(change.warnings == [.tightTransition(neighborTitle: "Lerngruppe", gapMinutes: 5)])
    }

    // MARK: 9 Kein Fenster

    @Test("Kein Fenster innerhalb von sieben Tagen: noSlot, keine Änderung")
    func noSlotForRequested() {
        let block = W.event("uebung3", "Übung 3", T.dec(28, 9), T.dec(28, 10), workBlock: true)
        let exams = W.event("klausuren", "Klausurphase", T.dec(-10, 0), T.dec(25, 0), calendar: W.fixedCalendar)
        let plan = W.plan([Self.move(block, to: T.dec(8, 14))], items: [block, exams])

        #expect(plan.changes.isEmpty)
        #expect(W.hasNoSlot(plan, title: "Übung 3"))
        #expect(plan.conflicts.contains(.overlap(
            title: "Klausurphase", interval: T.span(T.dec(-10, 0), T.dec(25, 0)), isFixed: true
        )))
    }

    @Test("Verdrängter Block ohne Fenster: noSlot und keine Änderung für ihn")
    func noSlotForDisplaced() throws {
        let block = W.event("uebung3", "Übung 3", T.dec(28, 9), T.dec(28, 10), workBlock: true)
        let before = W.event("klausuren", "Klausurphase", T.dec(-10, 0), T.dec(8, 14), calendar: W.fixedCalendar)
        let after = W.event("pruefungen", "Prüfungswoche", T.dec(8, 15), T.dec(25, 0), calendar: W.fixedCalendar)
        let group = W.event("lerngruppe", "Lerngruppe", T.dec(8, 14), T.dec(8, 15))
        let plan = W.plan([Self.move(block, to: T.dec(8, 14))], items: [block, before, after, group])

        #expect(plan.changes.count == 1)
        let change = try #require(W.changes(for: block, in: plan).first)
        #expect(change.new == T.span(T.dec(8, 14), T.dec(8, 15)))
        #expect(change.cause == .requested)
        #expect(W.changes(for: group, in: plan).isEmpty)
        #expect(W.hasNoSlot(plan, title: "Lerngruppe"))
        #expect(plan.conflicts.contains(.overlap(title: "Lerngruppe", interval: T.span(T.dec(8, 14), T.dec(8, 15)), isFixed: false)))
        #expect(!plan.conflicts.contains {
            if case .overlap(_, _, true) = $0 { return true }
            return false
        })
    }

    // MARK: 10 Tagesfenster

    @Test("Ausdrücklicher Wunsch ausserhalb des Tagesfensters bleibt bestehen und trägt outsideDayWindow")
    func explicitWishOutsideDayWindow() throws {
        let plan = W.plan([Self.move(Self.block, to: T.dec(8, 22, 30))], items: [Self.block])

        #expect(plan.conflicts.isEmpty)
        #expect(plan.changes.count == 1)
        let change = try #require(plan.changes.first)
        #expect(change.new == T.span(T.dec(8, 22, 30), T.dec(8, 23, 30)))
        #expect(change.cause == .requested)
        #expect(change.warnings == [.outsideDayWindow])
    }

    @Test("Vorgeschlagene Fenster liegen im Tagesfenster")
    func proposedSlotInsideDayWindow() throws {
        let concert = W.event("konzert", "Konzert", T.dec(8, 19), T.dec(8, 21, 30), calendar: W.fixedCalendar)
        let plan = W.plan([Self.move(Self.block, to: T.dec(8, 21))], items: [Self.block, concert])

        #expect(plan.conflicts == [.overlap(title: "Konzert", interval: T.span(T.dec(8, 19), T.dec(8, 21, 30)), isFixed: true)])
        let change = try #require(W.changes(for: Self.block, in: plan).first)
        // 21:30–22:30 läge ausserhalb; 17:50 (190) vor 18:00 (180 + 30) und Mittwoch 07:00 (600).
        #expect(change.new == T.span(T.dec(8, 17, 50), T.dec(8, 18, 50)))
        #expect(change.warnings.isEmpty)
    }

    // MARK: 11 earliest

    @Test("Kein Vorschlag beginnt vor snapshot.generatedAt")
    func noProposalBeforeNow() throws {
        let lecture = W.event("vorlesung", "Vorlesung", T.dec(8, 11), T.dec(8, 13), calendar: W.fixedCalendar)
        let items = [Self.block, lecture]
        let request = [Self.move(Self.block, to: T.dec(8, 11))]

        let early = W.plan(request, items: items, generatedAt: T.dec(7, 6))
        let earlyChange = try #require(W.changes(for: Self.block, in: early).first)
        #expect(earlyChange.new == T.span(T.dec(8, 9, 50), T.dec(8, 10, 50)))

        let late = W.plan(request, items: items, generatedAt: T.dec(8, 12))
        let lateChange = try #require(W.changes(for: Self.block, in: late).first)
        #expect(lateChange.new == T.span(T.dec(8, 13, 10), T.dec(8, 14, 10)))
        #expect(late.changes.allSatisfy { $0.new.start >= T.dec(8, 12) })
    }
}
