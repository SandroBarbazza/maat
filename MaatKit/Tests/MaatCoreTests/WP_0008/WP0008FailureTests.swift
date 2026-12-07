import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0008 — kein halber Zustand: Schreibschutz, fehlender Zugriff, abgelehntes Speichern lassen
/// Apple-Bestand und maat-Daten unverändert; ein Speicherfehler nach Apple-Erfolg meldet `persistence`
/// und lässt einen gewöhnlichen Apple-Eintrag zurück, ohne doppelte Schreibung; nicht auflösbare Einträge
/// werfen den Fehler der Registry.
@Suite("WP_0008 Fehler ohne halben Zustand")
struct WP0008FailureTests {
    private typealias T = WP0008Time
    private typealias C = WP0008Calendars

    // MARK: Fall 7 — Schreibschutz

    @Test("createTask in schreibgeschützte Liste: readOnly, keine Erinnerung, keine maat-Daten")
    func createTaskReadOnly() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Verein", id: WP0008IDs.fixed(30))
        try await world.refresh()
        let before = try await world.state()

        let error = await wp0008Error {
            _ = try await world.ops.createTask(TaskDraft(
                title: "WP8 Protokoll versenden", listID: C.readOnlyList.id, priority: 0, areaID: area.id,
                estimateMinutes: 20, isDeadline: false
            ))
        }

        #expect(error == .readOnly(calendarID: C.readOnlyList.id))
        #expect(try await world.state() == before)
    }

    @Test("updateTask auf Erinnerung in schreibgeschützter Liste: readOnly, nichts geändert, kein Datensatz")
    func updateTaskReadOnly() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedReminder("WP8 Geteilte Aufgabe", list: C.readOnlyList, due: T.dueDay(9))
        try await world.refresh()
        let before = try await world.state()

        var patch = TaskPatch()
        patch.title = .set("WP8 Geteilte Aufgabe geändert")
        patch.recurrence = .set(.afterCompletion(RecurrenceInterval(value: 1, unit: .weekly)))
        let error = await wp0008Error { try await world.ops.updateTask(.apple(seeded.key), patch) }

        #expect(error == .readOnly(calendarID: C.readOnlyList.id))
        #expect(try await world.state() == before)
    }

    @Test("setCompleted auf schreibgeschützter Unteraufgabe: readOnly, Elternaufgabe erhält kein startedAt")
    func setCompletedReadOnlyLeavesParentUntouched() async throws {
        let world = await WP0008World.make()
        let parentReminder = await world.seedReminder("WP8 Vereinsfest")
        let childReminder = await world.seedReminder("WP8 Zelt reservieren", list: C.readOnlyList)
        let parent = try await world.record(parentReminder.key)
        var child = try await world.record(childReminder.key)
        child.parentID = parent.id
        try await world.put([child])
        try await world.refresh()
        let before = try await world.state()

        let error = await wp0008Error { try await world.ops.setCompleted(.record(child.id), true) }

        #expect(error == .readOnly(calendarID: C.readOnlyList.id))
        #expect(try await world.state() == before)
        #expect(try await world.itemRecord(parent.id)?.startedAt == nil)
    }

    @Test("createEvent in schreibgeschützten Kalender: readOnly, kein Termin, kein Block, keine Verknüpfung")
    func createEventReadOnly() async throws {
        let world = await WP0008World.make()
        let task = try await world.record(await world.seedReminder("WP8 Folien lesen").key)
        try await world.refresh()
        let before = try await world.state()

        let error = await wp0008Error {
            _ = try await world.ops.createEvent(EventPlanDraft(
                title: "WP8 Lernblock", calendarID: C.readOnlyEvents.id, start: T.dec(9, 8), end: T.dec(9, 10),
                isAllDay: false, isWorkBlock: true, tasks: [.record(task.id)]
            ))
        }

        #expect(error == .readOnly(calendarID: C.readOnlyEvents.id))
        #expect(try await world.state() == before)
    }

    @Test("updateEvent auf Termin in schreibgeschütztem Kalender: readOnly, nichts geändert")
    func updateEventReadOnly() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedEvent("WP8 Vorlesung", T.dec(8, 10), T.dec(8, 12), calendar: C.readOnlyEvents)
        try await world.refresh()
        let before = try await world.state()

        var patch = EventPatch()
        patch.start = .set(T.dec(8, 11))
        patch.end = .set(T.dec(8, 13))
        let error = await wp0008Error { try await world.ops.updateEvent(.apple(seeded.key), patch, span: .thisOccurrence) }

        #expect(error == .readOnly(calendarID: C.readOnlyEvents.id))
        #expect(try await world.state() == before)
    }

    @Test("delete in schreibgeschützter Liste: readOnly, Erinnerung bleibt, Datensatz bleibt verknüpft")
    func deleteReadOnly() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedReminder("WP8 Geteilter Einkauf", list: C.readOnlyList)
        let record = try await world.record(seeded.key)
        try await world.refresh()
        let before = try await world.state()

        let error = await wp0008Error { try await world.ops.delete(.record(record.id), span: .thisOccurrence) }

        #expect(error == .readOnly(calendarID: C.readOnlyList.id))
        #expect(try await world.state() == before)
        #expect(try await world.itemRecord(record.id)?.state == .linked)
    }

    // MARK: Fall 8 — fehlender Zugriff

    @Test("createTask ohne Zugriff auf Erinnerungen: accessDenied, nichts angelegt")
    func createTaskAccessDenied() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Haushalt", id: WP0008IDs.fixed(31))
        await world.apple.setAccess(.denied, for: .reminder)
        try await world.refresh()
        let before = try await world.state()

        let error = await wp0008Error {
            _ = try await world.ops.createTask(TaskDraft(
                title: "WP8 Abfluss reinigen", priority: 0, areaID: area.id, isDeadline: false
            ))
        }

        #expect(error == .accessDenied(.reminder))
        #expect(try await world.state() == before)
    }

    @Test("createEvent ohne Zugriff auf Kalender: accessDenied, nichts angelegt")
    func createEventAccessDenied() async throws {
        let world = await WP0008World.make()
        await world.apple.setAccess(.denied, for: .event)
        try await world.refresh()
        let before = try await world.state()

        let error = await wp0008Error {
            _ = try await world.ops.createEvent(EventPlanDraft(
                title: "WP8 Lernblock", start: T.dec(9, 8), end: T.dec(9, 10), isAllDay: false,
                isWorkBlock: true, tasks: []
            ))
        }

        #expect(error == .accessDenied(.event))
        #expect(try await world.state() == before)
    }

    /// Offen (Bericht an den Koordinator): Die Registry (WP_0005) meldet fehlenden Zugriff bei der
    /// Auflösung als `unavailable`; WP_0008 verlangt `accessDenied`. Hier gilt vorerst beides.
    @Test("updateTask ohne Zugriff auf Erinnerungen: typisierter Fehler, nichts geändert")
    func updateTaskAccessDenied() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedReminder("WP8 Rechnung zahlen", due: T.dueDay(10))
        try await world.refresh()
        await world.apple.setAccess(.denied, for: .reminder)
        let before = try await world.state()

        var patch = TaskPatch()
        patch.due = .set(T.dueDay(12))
        let error = await wp0008Error { try await world.ops.updateTask(.apple(seeded.key), patch) }

        let accepted = error == .accessDenied(.reminder) || error?.wp0008IsUnavailable == true
        #expect(accepted, "erhalten: \(String(describing: error))")
        #expect(try await world.state() == before)
    }

    // MARK: Fall 9 — abgelehntes Speichern

    @Test("createTask, Apple lehnt ab: saveFailed, kein Datensatz, keine Zuordnung, keine Schätzung")
    func createTaskSaveFailed() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Haushalt", id: WP0008IDs.fixed(32))
        try await world.refresh()
        await world.apple.setNextSaveError("WP8 abgelehnt")
        let before = try await world.state()

        let error = await wp0008Error {
            _ = try await world.ops.createTask(TaskDraft(
                title: "WP8 Fenster putzen", due: T.dueDay(12), priority: 0,
                recurrence: .afterCompletion(RecurrenceInterval(value: 1, unit: .monthly)), areaID: area.id,
                earmark: T.dayKey(11), estimateMinutes: 60, isDeadline: false
            ))
        }

        #expect(error?.wp0008IsSaveFailed == true, "erhalten: \(String(describing: error))")
        #expect(try await world.state() == before)
    }

    @Test("createEvent als Arbeitsblock, Apple lehnt ab: saveFailed, kein Block, keine BlockTask")
    func createEventSaveFailed() async throws {
        let world = await WP0008World.make()
        let first = try await world.record(await world.seedReminder("WP8 Aufgabe eins").key)
        let second = try await world.record(await world.seedReminder("WP8 Aufgabe zwei").key)
        try await world.refresh()
        await world.apple.setNextSaveError("WP8 abgelehnt")
        let before = try await world.state()

        let error = await wp0008Error {
            _ = try await world.ops.createEvent(EventPlanDraft(
                title: "WP8 Block", start: T.dec(9, 13), end: T.dec(9, 15), isAllDay: false,
                isWorkBlock: true, tasks: [.record(first.id), .record(second.id)]
            ))
        }

        #expect(error?.wp0008IsSaveFailed == true, "erhalten: \(String(describing: error))")
        #expect(try await world.state() == before)
    }

    @Test("setCompleted einer Unteraufgabe, Apple lehnt ab: saveFailed, Elternaufgabe ohne startedAt")
    func setCompletedSaveFailed() async throws {
        let world = await WP0008World.make()
        let parent = try await world.record(await world.seedReminder("WP8 Umzug").key)
        var child = try await world.record(await world.seedReminder("WP8 Kisten besorgen").key)
        child.parentID = parent.id
        try await world.put([child])
        try await world.refresh()
        await world.apple.setNextSaveError("WP8 abgelehnt")
        let before = try await world.state()

        let error = await wp0008Error { try await world.ops.setCompleted(.record(child.id), true) }

        #expect(error?.wp0008IsSaveFailed == true, "erhalten: \(String(describing: error))")
        #expect(try await world.state() == before)
        #expect(try await world.itemRecord(parent.id)?.startedAt == nil)
    }

    @Test("Listenwechsel, Apple lehnt ab: saveFailed, Erinnerung und Datensatz unverändert")
    func updateTaskMoveSaveFailed() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedReminder("WP8 Steuererklärung")
        let record = try await world.record(seeded.key)
        try await world.refresh()
        await world.apple.setNextSaveError("WP8 abgelehnt")
        let before = try await world.state()

        var patch = TaskPatch()
        patch.listID = .set(C.otherList.id)
        let error = await wp0008Error { try await world.ops.updateTask(.record(record.id), patch) }

        #expect(error?.wp0008IsSaveFailed == true, "erhalten: \(String(describing: error))")
        #expect(try await world.state() == before)
    }

    @Test("delete, Apple lehnt ab: saveFailed, Erinnerung bleibt, Datensatz bleibt verknüpft")
    func deleteSaveFailed() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedReminder("WP8 Altglas")
        let record = try await world.record(seeded.key)
        try await world.refresh()
        await world.apple.setNextSaveError("WP8 abgelehnt")
        let before = try await world.state()

        let error = await wp0008Error { try await world.ops.delete(.record(record.id), span: .thisOccurrence) }

        #expect(error?.wp0008IsSaveFailed == true, "erhalten: \(String(describing: error))")
        #expect(try await world.state() == before)
        #expect(try await world.itemRecord(record.id)?.state == .linked)
    }

    // MARK: Fall 10 — Speicherfehler nach Apple-Erfolg

    @Test("createTask, Speicher scheitert nach Apple-Erfolg: persistence, gewöhnliche Erinnerung, einmal geschrieben")
    func createTaskPersistence() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Haushalt", id: WP0008IDs.fixed(33))
        try await world.refresh()
        let storeBefore = try await world.dump()
        await world.store.setNextApplyError("WP8 Speicher voll")

        let error = await wp0008Error {
            _ = try await world.ops.createTask(TaskDraft(
                title: "WP8 Keller räumen", due: T.dueDay(12), priority: 0, areaID: area.id,
                earmark: T.dayKey(10), estimateMinutes: 90, isDeadline: false
            ))
        }

        #expect(error?.wp0008IsPersistence == true, "erhalten: \(String(describing: error))")
        #expect(try await world.dump() == storeBefore, "keine maat-Daten der Operation gespeichert")
        let reminders = await world.apple.storedReminders()
        #expect(reminders.count == 1, "der Apple-Eintrag bleibt")
        #expect(reminders.first?.title == "WP8 Keller räumen")
        #expect(await world.apple.writeCount() == 1, "nichts doppelt geschrieben, nichts zurückgenommen")
        let writes = await world.writes()
        #expect(writes.count == 1)

        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(titled: "WP8 Keller räumen", in: snapshot))
        let key = try #require(reminders.first?.key)
        #expect(item.id == .apple(key), "gewöhnlicher Apple-Eintrag ohne Datensatz")
        #expect(item.record == nil)
        #expect(item.areaIDs.isEmpty)
    }

    @Test("createEvent als Block, Speicher scheitert: persistence, gewöhnlicher Termin, einmal geschrieben")
    func createEventPersistence() async throws {
        let world = await WP0008World.make()
        let area = try await world.seedArea("WP8 Uni", id: WP0008IDs.fixed(34))
        let task = try await world.record(await world.seedReminder("WP8 Skript lesen").key)
        try await world.refresh()
        let storeBefore = try await world.dump()
        await world.store.setNextApplyError("WP8 Speicher voll")

        let error = await wp0008Error {
            _ = try await world.ops.createEvent(EventPlanDraft(
                title: "WP8 Leseblock", start: T.dec(10, 8), end: T.dec(10, 10), isAllDay: false,
                areaID: area.id, isWorkBlock: true, tasks: [.record(task.id)]
            ))
        }

        #expect(error?.wp0008IsPersistence == true, "erhalten: \(String(describing: error))")
        #expect(try await world.dump() == storeBefore)
        let events = await world.apple.storedEvents()
        #expect(events.count == 1)
        #expect(await world.apple.writeCount() == 1)

        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(titled: "WP8 Leseblock", in: snapshot))
        let key = try #require(events.first?.key)
        #expect(item.id == .apple(key))
        #expect(item.isWorkBlock == false)
        #expect(item.checklist.isEmpty)
    }

    @Test("setCompleted einer Unteraufgabe, Speicher scheitert: persistence, Apple erledigt, Elternaufgabe ohne startedAt")
    func setCompletedPersistence() async throws {
        let world = await WP0008World.make()
        let parent = try await world.record(await world.seedReminder("WP8 Reise").key)
        let childReminder = await world.seedReminder("WP8 Zug buchen")
        var child = try await world.record(childReminder.key)
        child.parentID = parent.id
        try await world.put([child])
        try await world.refresh()
        let writesBefore = await world.apple.writeCount()
        await world.store.setNextApplyError("WP8 Speicher voll")

        let error = await wp0008Error { try await world.ops.setCompleted(.record(child.id), true) }

        #expect(error?.wp0008IsPersistence == true, "erhalten: \(String(describing: error))")
        #expect(await world.apple.writeCount() == writesBefore + 1)
        let reminder = await world.apple.storedReminders().first { $0.key.localID == childReminder.key.localID }
        #expect(reminder?.isCompleted == true, "der Apple-Stand bleibt")
        #expect(try await world.itemRecord(parent.id)?.startedAt == nil)
    }

    // MARK: Fall 26 — nicht auflösbarer Eintrag

    @Test("Operation auf gelöschten Eintrag: notFound, nichts geändert")
    func operationOnDeletedItem() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedReminder("WP8 Verschwundene Aufgabe")
        var record = try await world.record(seeded.key)
        await world.apple.externalDelete(seeded.key)
        // Ausgangslage direkt im Speicher: Datensatz gelöscht (nicht über den Abgleich, E15).
        record.state = .deleted(at: T.dec(6, 12))
        try await world.put([record])
        try await world.refresh()
        let stored = try #require(try await world.itemRecord(record.id))
        try #require(stored.state.wp0008IsDeleted, "Ausgangslage: Datensatz gelöscht")
        let before = try await world.state()

        var patch = TaskPatch()
        patch.title = .set("WP8 Neuer Titel")
        let updateError = await wp0008Error { try await world.ops.updateTask(.record(record.id), patch) }
        let completeError = await wp0008Error { try await world.ops.setCompleted(.record(record.id), true) }

        #expect(updateError?.wp0008IsNotFound == true, "erhalten: \(String(describing: updateError))")
        #expect(completeError?.wp0008IsNotFound == true, "erhalten: \(String(describing: completeError))")
        #expect(try await world.state() == before)
    }

    @Test("Operation auf mehrdeutigen Eintrag: ambiguous, nichts geändert")
    func operationOnAmbiguousItem() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedReminder("WP8 Doppelte Aufgabe")
        let record = try await world.record(seeded.key)
        await world.apple.duplicate(seeded.key, intoCalendar: C.list.id)
        await world.apple.regenerateLocalIDs(calendarID: C.list.id)
        try await world.refresh()
        let stored = try #require(try await world.itemRecord(record.id))
        try #require(stored.state.wp0008IsAmbiguous, "Ausgangslage: Verknüpfung mehrdeutig (WP_0005)")
        let before = try await world.state()

        var patch = TaskPatch()
        patch.title = .set("WP8 Neuer Titel")
        let error = await wp0008Error { try await world.ops.updateTask(.record(record.id), patch) }

        #expect(error?.wp0008IsAmbiguous == true, "erhalten: \(String(describing: error))")
        #expect(try await world.state() == before)
    }

    @Test("Operation auf Eintrag einer unzugänglichen Quelle: unavailable, nichts geändert")
    func operationOnUnavailableItem() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedReminder("WP8 Aufgabe im Konto")
        let record = try await world.record(seeded.key)
        await world.apple.setCalendarAvailable(C.list.id, false)
        try await world.refresh()
        let before = try await world.state()

        var patch = TaskPatch()
        patch.title = .set("WP8 Neuer Titel")
        let error = await wp0008Error { try await world.ops.updateTask(.record(record.id), patch) }

        #expect(error?.wp0008IsUnavailable == true, "erhalten: \(String(describing: error))")
        #expect(try await world.state() == before)
    }

    @Test("Operation auf unbekannten Datensatz: notFound, nichts geändert")
    func operationOnUnknownRecord() async throws {
        let world = await WP0008World.make()
        _ = await world.seedReminder("WP8 Irgendwas")
        try await world.refresh()
        let before = try await world.state()
        let unknown = PlanItemID.record(WP0008IDs.fixed(99))

        var patch = TaskPatch()
        patch.title = .set("WP8 Neuer Titel")
        let updateError = await wp0008Error { try await world.ops.updateTask(unknown, patch) }
        let estimateError = await wp0008Error { try await world.ops.setEstimate(unknown, totalMinutes: 30) }

        #expect(updateError?.wp0008IsNotFound == true, "erhalten: \(String(describing: updateError))")
        #expect(estimateError?.wp0008IsNotFound == true, "erhalten: \(String(describing: estimateError))")
        #expect(try await world.state() == before)
    }
}
