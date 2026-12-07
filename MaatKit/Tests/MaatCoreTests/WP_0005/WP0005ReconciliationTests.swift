import Foundation
import Testing
import MaatCore
import MaatFakes

/// Zu testendes Verhalten 3–10: Abgleich je Datensatz (verknüpft, mehrdeutig, unzugänglich, gelöscht).
@Suite("WP_0005 Abgleich: Identität, Mehrdeutigkeit, Unzugänglichkeit und Löschung", .timeLimit(.minutes(1)))
struct WP0005ReconciliationTests {

    // MARK: 3 Umbenennen von aussen (P2)

    @Test("Umbenennen von aussen: gleicher PlanItem mit neuem Titel, Bereich und Datensatz bleiben, lastKnown nachgeführt")
    func renameKeepsIdentity() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3")
        let record = try await world.link(reminder.key, title: "Übung 3")
        let area = try await world.area("Databases")
        try await world.assign(record, to: area)
        _ = try await world.engine.refresh()

        await world.rename(reminder.key, to: "Übung 3 (Teil B)")
        let snapshot = try await world.engine.refresh()

        let item = try #require(snapshot.wp0005Item(.record(record.id)))
        #expect(item.title == "Übung 3 (Teil B)")
        #expect(item.reminder?.title == "Übung 3 (Teil B)")
        #expect(item.areaIDs == [area.id])
        #expect(item.linkState == .linked)
        #expect(item.record?.id == record.id)
        #expect(snapshot.wp0005Items(localID: reminder.key.localID).count == 1)
        #expect(snapshot.wp0005Item(.apple(reminder.key)) == nil)
        #expect(try await world.store.all(ItemRecord.self).map(\.id) == [record.id])
        #expect(try await world.store.all(AreaAssignment.self).count == 1)
        let stored = try #require(try await world.stored(record.id))
        #expect(stored.lastKnown.title == "Übung 3 (Teil B)")
        #expect(stored.ref == reminder.key)
        #expect(item.record == stored)
        #expect(await world.apple.writeCount() == 0)
    }

    // MARK: 4 Listenwechsel mit neuer lokaler Kennung (P2)

    @Test("Listenwechsel von aussen mit neuer lokaler Kennung: verknüpft, ref nachgeführt, manuelle Zuordnung bleibt")
    func listChangeFollowsReference() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        let manual = try await world.area("Databases")
        let sourceA = try await world.area("Uni")
        let sourceB = try await world.area("Projekte")
        try await world.assign(record, to: manual)
        try await world.source(sourceA, calendarID: "liste-a", entity: .reminder)
        try await world.source(sourceB, calendarID: "liste-b", entity: .reminder)
        try await world.book(record, minutes: 35)
        let first = try await world.engine.refresh()
        #expect(first.wp0005Item(.record(record.id))?.areaIDs == [manual.id, sourceA.id])

        await world.move(reminder.key, to: "liste-b")
        let newKey = try #require(await world.currentReminderKey(externalID: reminder.key.externalID, list: "liste-b"))
        #expect(newKey.localID != reminder.key.localID)
        let snapshot = try await world.engine.refresh()

        let item = try #require(snapshot.wp0005Item(.record(record.id)))
        #expect(item.linkState == .linked)
        #expect(item.calendarID == "liste-b")
        #expect(item.reminder?.key == newKey)
        #expect(item.areaIDs == [manual.id, sourceB.id])
        #expect(item.bookedSeconds == (try await world.ledgerSeconds(record.id)))
        #expect(snapshot.wp0005Item(.apple(newKey)) == nil)
        #expect(snapshot.history.isEmpty)
        let stored = try #require(try await world.stored(record.id))
        #expect(stored.ref == newKey)
        #expect(stored.ref.externalID == reminder.key.externalID)
        #expect(stored.ref.sourceID == WP0005Fixture.sourceA)
        #expect(stored.lastKnown.calendarID == "liste-b")
        #expect(stored.state == .linked)
        #expect(try await world.store.all(AreaAssignment.self).map(\.itemID) == [record.id])
    }

    @Test("Kalenderwechsel eines Termins von aussen mit neuer lokaler Kennung: Datensatz bleibt verknüpft")
    func eventCalendarChangeFollowsReference() async throws {
        let world = await WP0005World()
        let event = await world.event("Lernblock", calendar: "kal-a")
        let record = try await world.link(event.key, title: "Lernblock", isWorkBlock: true)
        _ = try await world.engine.refresh()

        await world.move(event.key, to: "kal-b")
        let newKey = try #require(await world.currentEventKey(externalID: event.key.externalID, calendar: "kal-b"))
        let snapshot = try await world.engine.refresh()

        let item = try #require(snapshot.wp0005Item(.record(record.id)))
        #expect(item.linkState == .linked)
        #expect(item.calendarID == "kal-b")
        #expect(item.isWorkBlock)
        #expect(item.event?.key.localID == newKey.localID)
        #expect(try await world.stored(record.id)?.ref == newKey)
        #expect(snapshot.wp0005Items(localID: newKey.localID).count == 1)
    }

    // MARK: 5 Vollständige Neuvergabe lokaler Kennungen

    @Test("Neuvergabe aller lokalen Kennungen: alle Datensätze bleiben über die externe Kennung verknüpft")
    func regeneratedLocalIDs() async throws {
        let world = await WP0005World()
        let lecture = await world.event("Vorlesung", calendar: "kal-a", start: WP0005Time.date(2026, 12, 7, 10))
        let block = await world.event("Lernblock", calendar: "kal-a", start: WP0005Time.date(2026, 12, 8, 14))
        let task = await world.reminder("Übung 3", list: "liste-a")
        let lectureRecord = try await world.link(lecture.key, title: "Vorlesung")
        let blockRecord = try await world.link(block.key, title: "Lernblock", isWorkBlock: true)
        let taskRecord = try await world.link(task.key, title: "Übung 3")
        try await world.put([Estimate(id: world.ids.next(), itemID: taskRecord.id, totalMinutes: 90)])
        _ = try await world.engine.refresh()

        await world.apple.regenerateLocalIDs(calendarID: "kal-a")
        await world.apple.regenerateLocalIDs(calendarID: "liste-a")
        let snapshot = try await world.engine.refresh()

        for (record, original) in [(lectureRecord, lecture.key), (blockRecord, block.key), (taskRecord, task.key)] {
            let item = try #require(snapshot.wp0005Item(.record(record.id)))
            #expect(item.linkState == .linked)
            let stored = try #require(try await world.stored(record.id))
            #expect(stored.state == .linked)
            #expect(stored.ref.localID != original.localID)
            #expect(stored.ref.externalID == original.externalID)
            #expect(snapshot.wp0005Items(localID: stored.ref.localID).count == 1)
        }
        #expect(snapshot.wp0005Item(.record(taskRecord.id))?.estimateMinutes == 90)
        #expect(snapshot.items.count == 3)
        #expect(snapshot.history.isEmpty)
        #expect(try await world.store.all(ItemRecord.self).count == 3)
    }

    // MARK: 6 Kopie mit gleicher externer Kennung

    @Test("Kopie in anderer Liste derselben Quelle: Auflösung über die Liste bleibt eindeutig")
    func duplicateResolvedByCalendar() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        let copyKey = await world.apple.duplicate(reminder.key, intoCalendar: "liste-b")
        #expect(copyKey.externalID == reminder.key.externalID)
        let first = try await world.engine.refresh()
        #expect(first.wp0005Item(.record(record.id))?.calendarID == "liste-a")
        #expect(first.wp0005Item(.apple(copyKey)) != nil)

        await world.apple.regenerateLocalIDs(calendarID: "liste-a")
        let originalKey = try #require(await world.currentReminderKey(externalID: reminder.key.externalID, list: "liste-a"))
        let snapshot = try await world.engine.refresh()

        let item = try #require(snapshot.wp0005Item(.record(record.id)))
        #expect(item.linkState == .linked)
        #expect(item.calendarID == "liste-a")
        #expect(item.reminder?.key == originalKey)
        #expect(try await world.stored(record.id)?.ref == originalKey)
        #expect(snapshot.wp0005Item(.apple(copyKey)) != nil)
        #expect(!snapshot.issues.contains(.ambiguousLink(record.id)))
    }

    @Test("Kopie eines Termins in anderem Kalender derselben Quelle: Auflösung über den Kalender bleibt eindeutig")
    func duplicateEventResolvedByCalendar() async throws {
        let world = await WP0005World()
        let event = await world.event("Lernblock", calendar: "kal-a")
        let record = try await world.link(event.key, title: "Lernblock")
        let copyKey = await world.apple.duplicate(event.key, intoCalendar: "kal-b")
        _ = try await world.engine.refresh()

        await world.apple.regenerateLocalIDs(calendarID: "kal-a")
        let originalKey = try #require(await world.currentEventKey(externalID: event.key.externalID, calendar: "kal-a"))
        let snapshot = try await world.engine.refresh()

        #expect(snapshot.wp0005Item(.record(record.id))?.calendarID == "kal-a")
        #expect(try await world.stored(record.id)?.ref == originalKey)
        #expect(snapshot.wp0005Item(.apple(copyKey)) != nil)
        #expect(!snapshot.issues.contains(.ambiguousLink(record.id)))
    }

    @Test("Kopie in einer anderen Quelle zählt nicht als Treffer: Listenwechsel bleibt eindeutig")
    func duplicateInOtherSourceIgnored() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        let foreignCopy = await world.apple.duplicate(reminder.key, intoCalendar: "liste-c")
        _ = try await world.engine.refresh()
        // Original wechselt nach liste-b (neue lokale Kennung); die Kopie liegt in Quelle B.
        await world.move(reminder.key, to: "liste-b")
        let movedKey = try #require(await world.currentReminderKey(externalID: reminder.key.externalID, list: "liste-b"))

        let snapshot = try await world.engine.refresh()

        let item = try #require(snapshot.wp0005Item(.record(record.id)))
        #expect(item.linkState == .linked)
        #expect(item.calendarID == "liste-b")
        #expect(try await world.stored(record.id)?.ref == movedKey)
        #expect(snapshot.wp0005Item(.apple(foreignCopy)) != nil)
        #expect(!snapshot.issues.contains(.ambiguousLink(record.id)))
    }

    @Test("Mehrdeutig, wenn auch der Kalender nicht unterscheidet: Referenz und alle maat-Daten bleiben, issues meldet es")
    func ambiguousKeepsData() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        let area = try await world.area("Databases")
        try await world.assign(record, to: area)
        try await world.put([
            Estimate(id: world.ids.next(), itemID: record.id, totalMinutes: 120),
            Earmark(id: world.ids.next(), itemID: record.id, day: DayKey(year: 2026, month: 12, day: 9)),
        ])
        try await world.book(record, minutes: 35)
        let copyKey = await world.apple.duplicate(reminder.key, intoCalendar: "liste-a")
        let first = try await world.engine.refresh()
        #expect(first.wp0005Item(.record(record.id))?.linkState == .linked)
        #expect(first.wp0005Item(.apple(copyKey)) != nil)
        let dataBefore = try await world.maatData()
        let refBefore = try #require(try await world.stored(record.id)).ref
        let detectedAt = world.clock.now()

        await world.apple.regenerateLocalIDs(calendarID: "liste-a")
        let snapshot = try await world.engine.refresh()

        #expect(snapshot.issues.contains(.ambiguousLink(record.id)))
        #expect(snapshot.wp0005History(.record(record.id)) == nil)
        #expect(try await world.maatData() == dataBefore)
        let stored = try #require(try await world.stored(record.id))
        #expect(stored.ref == refBefore)
        #expect(stored.state == .linked || stored.state == .ambiguous(since: detectedAt))
        if let item = snapshot.wp0005Item(.record(record.id)) {
            #expect(item.linkState == .ambiguous(since: detectedAt))
        }
        #expect(await world.apple.writeCount() == 0)

        // Wiederholtes Feststellen: since bleibt, nichts ändert sich.
        world.clock.advance(3_600)
        let again = try await world.engine.refresh()
        #expect(again.issues.contains(.ambiguousLink(record.id)))
        #expect(try await world.maatData() == dataBefore)
        let storedAgain = try #require(try await world.stored(record.id))
        #expect(storedAgain.state == .linked || storedAgain.state == .ambiguous(since: detectedAt))
        if let item = again.wp0005Item(.record(record.id)) {
            #expect(item.linkState == .ambiguous(since: detectedAt))
        }

        // Entfällt die Kopie, ist die Verknüpfung wieder eindeutig, ohne Datenverlust.
        let copies = await world.apple.storedReminders().filter { $0.key.externalID == reminder.key.externalID }
        #expect(copies.count == 2)
        if let second = copies.last {
            await world.apple.externalDelete(second.key)
        }
        let resolved = try await world.engine.refresh()
        let item = try #require(resolved.wp0005Item(.record(record.id)))
        #expect(item.linkState == .linked)
        #expect(item.areaIDs == [area.id])
        #expect(item.estimateMinutes == 120)
        #expect(Set(item.earmarks) == [DayKey(year: 2026, month: 12, day: 9)])
        #expect(!resolved.issues.contains(.ambiguousLink(record.id)))
        #expect(try await world.stored(record.id)?.state == .linked)
    }

    // MARK: 7 Serientermin

    @Test("Serientermin: Datensätze zweier Instanzen bleiben über occurrenceDate getrennt, auch nach Verschieben")
    func seriesInstancesStaySeparate() async throws {
        let world = await WP0005World()
        let start = WP0005Time.date(2026, 12, 7, 10)
        let master = await world.event("Vorlesung", start: start, recurrence: WP0005Fixture.daily(count: 3))
        let window = DateInterval(start: WP0005Time.startOfDay(2026, 12, 7), end: WP0005Time.startOfDay(2026, 12, 10))
        let occurrences = try await world.apple.events(in: window, calendarIDs: nil)
        try #require(occurrences.count == 3)
        let monday = occurrences[0]
        let tuesday = occurrences[1]
        #expect(monday.key.localID == tuesday.key.localID)
        let mondayRecord = try await world.link(monday.key, title: "Vorlesung")
        let tuesdayRecord = try await world.link(tuesday.key, title: "Vorlesung")
        try await world.put([
            Estimate(id: world.ids.next(), itemID: mondayRecord.id, totalMinutes: 30),
            Estimate(id: world.ids.next(), itemID: tuesdayRecord.id, totalMinutes: 45),
        ])

        var patch = EventPatch()
        patch.start = .set(WP0005Time.date(2026, 12, 8, 13))
        patch.end = .set(WP0005Time.date(2026, 12, 8, 14))
        await world.apple.externalUpdateEvent(tuesday.key, patch, span: .thisOccurrence)
        let snapshot = try await world.engine.refresh()

        let mondayItem = try #require(snapshot.wp0005Item(.record(mondayRecord.id)))
        let tuesdayItem = try #require(snapshot.wp0005Item(.record(tuesdayRecord.id)))
        #expect(mondayItem.event?.start == start)
        #expect(mondayItem.estimateMinutes == 30)
        #expect(tuesdayItem.event?.start == WP0005Time.date(2026, 12, 8, 13))
        #expect(tuesdayItem.event?.key.occurrenceDate == tuesday.key.occurrenceDate)
        #expect(tuesdayItem.estimateMinutes == 45)
        #expect(try await world.stored(mondayRecord.id)?.ref.occurrenceDate == monday.key.occurrenceDate)
        #expect(try await world.stored(tuesdayRecord.id)?.ref.occurrenceDate == tuesday.key.occurrenceDate)
        let seriesItems = snapshot.wp0005Items(localID: master.key.localID)
        #expect(seriesItems.count == 3)
        #expect(Set(seriesItems.map(\.id)).count == 3)
        let wednesday = try #require(seriesItems.first { $0.record == nil })
        #expect(wednesday.id == .apple(occurrences[2].key))
        #expect(wednesday.series == SeriesInfo(seriesID: nil, recurrence: .calendar(WP0005Fixture.daily(count: 3))))
    }

    @Test("Serientermin nach Neuvergabe der lokalen Kennungen: Instanzen bleiben getrennt und behalten occurrenceDate")
    func seriesInstancesSurviveRegeneration() async throws {
        let world = await WP0005World()
        let start = WP0005Time.date(2026, 12, 7, 10)
        _ = await world.event("Vorlesung", start: start, recurrence: WP0005Fixture.daily(count: 3))
        let window = DateInterval(start: WP0005Time.startOfDay(2026, 12, 7), end: WP0005Time.startOfDay(2026, 12, 10))
        let occurrences = try await world.apple.events(in: window, calendarIDs: nil)
        try #require(occurrences.count == 3)
        let mondayRecord = try await world.link(occurrences[0].key, title: "Vorlesung")
        let tuesdayRecord = try await world.link(occurrences[1].key, title: "Vorlesung")
        _ = try await world.engine.refresh()

        await world.apple.regenerateLocalIDs(calendarID: "kal-a")
        let snapshot = try await world.engine.refresh()

        let mondayItem = try #require(snapshot.wp0005Item(.record(mondayRecord.id)))
        let tuesdayItem = try #require(snapshot.wp0005Item(.record(tuesdayRecord.id)))
        #expect(mondayItem.event?.start == start)
        #expect(tuesdayItem.event?.start == WP0005Time.date(2026, 12, 8, 10))
        let mondayStored = try #require(try await world.stored(mondayRecord.id))
        let tuesdayStored = try #require(try await world.stored(tuesdayRecord.id))
        #expect(mondayStored.ref.localID != occurrences[0].key.localID)
        #expect(mondayStored.ref.occurrenceDate == occurrences[0].key.occurrenceDate)
        #expect(tuesdayStored.ref.occurrenceDate == occurrences[1].key.occurrenceDate)
        #expect(mondayStored.state == .linked)
        #expect(tuesdayStored.state == .linked)
        #expect(snapshot.items.count == 3)
    }

    // MARK: 8 Unzugängliche Quelle

    @Test("Unzugängliche Liste: unavailable, Datensatz und Zuordnungen bleiben, kein Verlauf; nach Rückkehr wieder linked")
    func unavailableListAndReturn() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        let area = try await world.area("Databases")
        try await world.assign(record, to: area)
        try await world.put([Estimate(id: world.ids.next(), itemID: record.id, totalMinutes: 60)])
        try await world.book(record, minutes: 35)
        _ = try await world.engine.refresh()
        let dataBefore = try await world.maatData()
        let detectedAt = world.clock.now()

        await world.apple.setCalendarAvailable("liste-a", false)
        let snapshot = try await world.engine.refresh()

        #expect(snapshot.wp0005History(.record(record.id)) == nil)
        #expect(snapshot.history.isEmpty)
        #expect(try await world.maatData() == dataBefore)
        try await Self.expectUnavailable(world, snapshot, record.id, since: detectedAt)

        world.clock.advance(3_600)
        let again = try await world.engine.refresh()
        #expect(again.history.isEmpty)
        #expect(try await world.maatData() == dataBefore)
        try await Self.expectUnavailable(world, again, record.id, since: detectedAt)

        await world.apple.setCalendarAvailable("liste-a", true)
        let restored = try await world.engine.refresh()
        let item = try #require(restored.wp0005Item(.record(record.id)))
        #expect(item.linkState == .linked)
        #expect(item.areaIDs == [area.id])
        #expect(item.estimateMinutes == 60)
        #expect(item.reminder?.key == reminder.key)
        #expect(restored.history.isEmpty)
        #expect(try await world.stored(record.id)?.state == .linked)
        #expect(try await world.maatData() == dataBefore)
    }

    @Test("Unzugänglicher Terminkalender: unavailable statt gelöscht; nach Rückkehr wieder linked")
    func unavailableCalendarAndReturn() async throws {
        let world = await WP0005World()
        let event = await world.event("Lernblock", calendar: "kal-b")
        let record = try await world.link(event.key, title: "Lernblock", isWorkBlock: true)
        _ = try await world.engine.refresh()
        let dataBefore = try await world.maatData()
        let detectedAt = world.clock.now()

        await world.apple.setCalendarAvailable("kal-b", false)
        let snapshot = try await world.engine.refresh()

        #expect(snapshot.history.isEmpty)
        #expect(try await world.maatData() == dataBefore)
        try await Self.expectUnavailable(world, snapshot, record.id, since: detectedAt)

        await world.apple.setCalendarAvailable("kal-b", true)
        let restored = try await world.engine.refresh()
        #expect(restored.wp0005Item(.record(record.id))?.linkState == .linked)
        #expect(try await world.stored(record.id)?.state == .linked)
    }

    /// «Zustand unavailable»: sichtbar im gespeicherten Datensatz oder im PlanItem; nie gelöscht oder mehrdeutig.
    private static func expectUnavailable(
        _ world: WP0005World, _ snapshot: PlanningSnapshot, _ id: MaatID, since: Date,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let stored = try #require(try await world.stored(id), sourceLocation: sourceLocation)
        let storedUnavailable = stored.state == .unavailable(since: since)
        let observedUnavailable = snapshot.wp0005Item(.record(id))?.linkState == .unavailable(since: since)
        #expect(storedUnavailable || observedUnavailable, sourceLocation: sourceLocation)
        #expect(stored.state == .linked || storedUnavailable, sourceLocation: sourceLocation)
        if let item = snapshot.wp0005Item(.record(id)) {
            #expect(item.linkState == .unavailable(since: since), sourceLocation: sourceLocation)
        }
    }

    // MARK: 9 Tatsächliche Löschung (P3)

    @Test("Tatsächliche Löschung (E15): erst vorläufig unavailable, ab 60 s bestätigt deleted und in history; deleted bleibt")
    func deletionMovesToHistory() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        let manual = try await world.area("Databases")
        let viaSource = try await world.area("Uni")
        try await world.assign(record, to: manual)
        try await world.source(viaSource, calendarID: "liste-a", entity: .reminder)
        try await world.book(record, minutes: 35)
        await world.rename(reminder.key, to: "Übung 3 abgeben")
        _ = try await world.engine.refresh()
        #expect(try await world.stored(record.id)?.lastKnown.title == "Übung 3 abgeben")
        let dataBefore = try await world.maatData()
        let firstFinding = world.clock.now()

        // Erstes Laden ohne Treffer: vorläufig, weder in items noch in history.
        await world.apple.externalDelete(reminder.key)
        let provisional = try await world.engine.refresh()
        #expect(provisional.wp0005Item(.record(record.id)) == nil)
        #expect(provisional.wp0005Items(localID: reminder.key.localID).isEmpty)
        #expect(provisional.wp0005History(.record(record.id)) == nil)
        #expect(provisional.history.isEmpty)
        #expect(!provisional.issues.contains(.sourceUnavailable(calendarID: "liste-a")))
        #expect(try await world.stored(record.id)?.state == .unavailable(since: firstFinding))
        #expect(try await world.maatData() == dataBefore)

        // Bestätigung ab 60 Sekunden nach dem ersten Feststellen.
        world.clock.advance(60)
        let snapshot = try await world.engine.refresh()

        #expect(snapshot.wp0005Item(.record(record.id)) == nil)
        let entry = try #require(snapshot.wp0005History(.record(record.id)))
        #expect(entry.title == "Übung 3 abgeben")
        #expect(entry.calendarID == "liste-a")
        #expect(entry.entity == .reminder)
        #expect(entry.areaIDs == [manual.id, viaSource.id])
        #expect(entry.bookedSeconds == (try await world.ledgerSeconds(record.id)))
        #expect(snapshot.history.count == 1)
        let stored = try #require(try await world.stored(record.id))
        guard case .deleted = stored.state else {
            Issue.record("Nach Bestätigung muss der Datensatz gelöscht sein")
            return
        }
        let deletedState = stored.state
        #expect(entry.linkState == deletedState)
        #expect(try await world.store.all(AreaAssignment.self).map(\.itemID) == [record.id])
        #expect(try await world.store.all(SessionEvent.self).count == 2)

        world.clock.advance(3_600)
        let again = try await world.engine.refresh()
        #expect(again.wp0005Item(.record(record.id)) == nil)
        #expect(again.wp0005History(.record(record.id))?.linkState == deletedState)
        #expect(try await world.stored(record.id)?.state == deletedState)

        // Wie nach einem Neustart: eine neue Engine auf demselben Store zeigt denselben Verlauf.
        let restarted = try await world.freshEngine().refresh()
        #expect(restarted.wp0005Item(.record(record.id)) == nil)
        #expect(restarted.wp0005History(.record(record.id))?.linkState == deletedState)
        #expect(restarted.wp0005History(.record(record.id))?.areaIDs == [manual.id, viaSource.id])
    }

    @Test("Gelöscht ist endgültig: spätere Unzugänglichkeit, fehlender Zugriff oder ein Treffer der Kennung ändern nichts")
    func deletionIsFinal() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 3", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 3")
        // Kopie in einer anderen Quelle: kein Treffer «in derselben Quelle».
        let foreignCopy = await world.apple.duplicate(reminder.key, intoCalendar: "liste-c")
        _ = try await world.engine.refresh()

        await world.apple.externalDelete(reminder.key)
        _ = try await world.engine.refresh()
        world.clock.advance(60)
        let snapshot = try await world.engine.refresh()
        let deletedState = try #require(try await world.stored(record.id)).state
        guard case .deleted = deletedState else {
            Issue.record("Nach Bestätigung muss der Datensatz gelöscht sein")
            return
        }
        #expect(snapshot.wp0005History(.record(record.id))?.linkState == deletedState)
        #expect(snapshot.wp0005Item(.apple(foreignCopy)) != nil)

        world.clock.advance(600)
        await world.apple.setCalendarAvailable("liste-a", false)
        _ = try await world.engine.refresh()
        await world.apple.setAccess(.denied, for: .reminder)
        _ = try await world.engine.refresh()
        await world.apple.setAccess(.fullAccess, for: .reminder)
        await world.apple.setCalendarAvailable("liste-a", true)
        // Die Kopie wandert in die Quelle des Datensatzes: jetzt gäbe es einen Treffer über die externe Kennung.
        await world.move(foreignCopy, to: "liste-a")
        let final = try await world.engine.refresh()

        #expect(try await world.stored(record.id)?.state == deletedState)
        #expect(final.wp0005Item(.record(record.id)) == nil)
        #expect(final.wp0005History(.record(record.id))?.linkState == deletedState)
        #expect(final.wp0005Items(titled: "Übung 3").allSatisfy { $0.record == nil })
    }

    // MARK: 10 Erledigt vor mehr als 30 Tagen; ausserhalb des Fensters

    @Test("Vor mehr als 30 Tagen erledigte Erinnerung mit Datensatz gilt nicht als gelöscht")
    func oldCompletedReminderNotDeleted() async throws {
        let world = await WP0005World()
        let reminder = await world.reminder("Übung 1", list: "liste-a")
        let record = try await world.link(reminder.key, title: "Übung 1")
        await world.complete(reminder.key, at: WP0005Time.adding(days: -40, to: WP0005Time.now))

        let snapshot = try await world.engine.refresh()

        #expect(snapshot.wp0005History(.record(record.id)) == nil)
        #expect(snapshot.history.isEmpty)
        let stored = try #require(try await world.stored(record.id))
        #expect(stored.state == .linked)
        #expect(stored.lastKnown.isCompleted)
        world.clock.advance(3_600)
        _ = try await world.engine.refresh()
        #expect(try await world.stored(record.id)?.state == .linked)
    }

    @Test("Termin mit Datensatz ausserhalb des Fensters gilt nicht als gelöscht (direkter Abruf)")
    func eventOutsideWindowNotDeleted() async throws {
        let world = await WP0005World()
        let event = await world.event("Projektabgabe", start: WP0005Time.adding(days: 100, to: WP0005Time.now))
        let record = try await world.link(event.key, title: "Projektabgabe", isDeadline: true)
        await world.rename(event.key, to: "Projektabgabe Databases")

        let snapshot = try await world.engine.refresh()

        #expect(snapshot.history.isEmpty)
        let stored = try #require(try await world.stored(record.id))
        #expect(stored.state == .linked)
        // Gefunden über den direkten Abruf: lastKnown ist nachgeführt.
        #expect(stored.lastKnown.title == "Projektabgabe Databases")
    }

    @Test("Serieninstanz mit Datensatz ausserhalb des Fensters gilt nicht als gelöscht")
    func seriesOccurrenceOutsideWindowNotDeleted() async throws {
        let world = await WP0005World()
        let start = WP0005Time.date(2026, 10, 5, 10)
        _ = await world.event("Kolloquium", start: start,
                              recurrence: RecurrenceRule(frequency: .weekly, interval: 1, weekdays: nil, endDate: nil,
                                                         occurrenceCount: 20))
        let early = DateInterval(start: WP0005Time.startOfDay(2026, 10, 5), end: WP0005Time.startOfDay(2026, 10, 13))
        let occurrences = try await world.apple.events(in: early, calendarIDs: nil)
        let second = try #require(occurrences.count == 2 ? occurrences[1] : nil)
        let record = try await world.link(second.key, title: "Kolloquium")
        await world.rename(second.key, to: "Kolloquium (Gast)")

        let snapshot = try await world.engine.refresh()

        #expect(snapshot.history.isEmpty)
        let stored = try #require(try await world.stored(record.id))
        #expect(stored.state == .linked)
        #expect(stored.ref.occurrenceDate == second.key.occurrenceDate)
        // Gefunden über den direkten Abruf der Instanz: lastKnown ist nachgeführt.
        #expect(stored.lastKnown.title == "Kolloquium (Gast)")
    }
}
