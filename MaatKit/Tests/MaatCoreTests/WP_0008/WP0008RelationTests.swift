import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0008 — Beziehungen in maat (L12, L13, L14): Vormerkung, Unteraufgaben, Fristen, Abhängigkeiten,
/// manueller Beginn, Abhaken überall sichtbar.
@Suite("WP_0008 Beziehungen")
struct WP0008RelationTests {
    private typealias T = WP0008Time
    private typealias C = WP0008Calendars

    // MARK: Fall 12 — Vormerkung

    @Test("setEarmark: Aufgabe am vorgemerkten Tag, Fälligkeit bleibt an anderem Tag, Kanban «Offen»; ohne Doppel; entfernen")
    func earmarkKeepsDueAndOpen() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedReminder("WP8 Präsentation üben", due: T.dueDay(10))
        try await world.refresh()

        try await world.ops.setEarmark(.apple(seeded.key), day: T.dayKey(8), present: true)

        #expect(await world.apple.writeCount() == 0, "Vormerkung ist maat-Datum")
        var snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(titled: "WP8 Präsentation üben", in: snapshot))
        #expect(item.earmarks == [T.dayKey(8)])
        #expect(item.reminder?.due == T.dueDay(10))
        #expect(item.kanban == .open)
        let earmarked = Projections.day(T.dayKey(8), in: snapshot, calendar: T.calendar)
        #expect(earmarked.earmarked.map(\.id).contains(item.id))
        let dueDay = Projections.day(T.dayKey(10), in: snapshot, calendar: T.calendar)
        #expect(dueDay.due.map(\.id).contains(item.id))

        try await world.ops.setEarmark(item.id, day: T.dayKey(8), present: true)
        #expect(try await world.store.all(Earmark.self).count == 1, "wiederholt ohne Doppel")

        try await world.ops.setEarmark(item.id, day: T.dayKey(8), present: false)
        #expect(try await world.store.all(Earmark.self).isEmpty)
        snapshot = try await world.refresh()
        #expect(WP0008World.item(item.id, in: snapshot)?.earmarks.isEmpty == true)
    }

    @Test("Vormerkung aus dem Entwurf: am vorgemerkten Tag sichtbar, fällig an anderem Tag, «Offen»")
    func earmarkFromDraft() async throws {
        let world = await WP0008World.make()

        let id = try await world.ops.createTask(TaskDraft(
            title: "WP8 Quellen sichten", due: T.dueDay(11), priority: 0, earmark: T.dayKey(9), isDeadline: false
        ))

        let snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(id, in: snapshot))
        #expect(item.kanban == .open)
        #expect(item.reminder?.due == T.dueDay(11))
        #expect(Projections.day(T.dayKey(9), in: snapshot, calendar: T.calendar).earmarked.map(\.id).contains(id))
        #expect(Projections.day(T.dayKey(11), in: snapshot, calendar: T.calendar).due.map(\.id).contains(id))
    }

    // MARK: Fall 13 (P4) — Unteraufgaben

    @Test("Unteraufgaben: erste erledigt → Eltern «In Arbeit»; letzte erledigt → Fortschritt voll, Eltern offen; erst ausdrücklich erledigt")
    func subtasksProgressAndExplicitCompletion() async throws {
        let world = await WP0008World.make()
        let parent = await world.seedReminder("WP8 Projekt abgeben", due: T.dueAt(11, 17))
        let childOne = await world.seedReminder("WP8 Tests bearbeiten", due: T.dueDay(10))
        let childTwo = await world.seedReminder("WP8 Doku schreiben")
        try await world.refresh()

        try await world.ops.setParent(.apple(childOne.key), parent: .apple(parent.key))
        try await world.ops.setParent(.apple(childTwo.key), parent: .apple(parent.key))
        var snapshot = try await world.refresh()
        let parentID = try #require(WP0008World.item(titled: "WP8 Projekt abgeben", in: snapshot)?.id)
        let oneID = try #require(WP0008World.item(titled: "WP8 Tests bearbeiten", in: snapshot)?.id)
        let twoID = try #require(WP0008World.item(titled: "WP8 Doku schreiben", in: snapshot)?.id)
        var parentItem = try #require(WP0008World.item(parentID, in: snapshot))
        #expect(Set(parentItem.children) == [oneID, twoID])
        #expect(parentItem.kanban == .open)
        #expect(await world.apple.writeCount() == 0, "Hierarchie liegt in maat")

        let firstCompletion = T.dec(7, 10)
        world.clock.set(firstCompletion)
        try await world.ops.setCompleted(oneID, true)
        snapshot = try await world.refresh()
        parentItem = try #require(WP0008World.item(parentID, in: snapshot))
        #expect(parentItem.kanban == .inProgress)
        #expect(parentItem.progress == ItemProgress(done: 1, total: 2))
        #expect(parentItem.reminder?.isCompleted == false)
        let parentRecordID = try #require(parentID.wp0008RecordID)
        #expect(try await world.itemRecord(parentRecordID)?.startedAt == firstCompletion)

        world.clock.set(T.dec(7, 16))
        try await world.ops.setCompleted(twoID, true)
        snapshot = try await world.refresh()
        parentItem = try #require(WP0008World.item(parentID, in: snapshot))
        #expect(parentItem.progress == ItemProgress(done: 2, total: 2))
        #expect(parentItem.reminder?.isCompleted == false, "die Elternaufgabe wird nie mit erledigt")
        #expect(parentItem.kanban == .inProgress)
        #expect(try await world.itemRecord(parentRecordID)?.startedAt == firstCompletion, "startedAt nur setzen, wenn leer")
        let writesSoFar = await world.writes()
        #expect(!writesSoFar.contains { $0.targetLocalID == parent.key.localID }, "kein Schreiben auf die Elternaufgabe")
        #expect(writesSoFar.count == 2)

        try await world.ops.setCompleted(parentID, true)
        snapshot = try await world.refresh()
        parentItem = try #require(WP0008World.item(parentID, in: snapshot))
        #expect(parentItem.reminder?.isCompleted == true)
        #expect(parentItem.kanban == .done)
        let stored = await world.apple.storedReminders().first { $0.key.localID == parent.key.localID }
        #expect(stored?.isCompleted == true)
    }

    @Test("setParent mit nil löst die Hierarchie")
    func setParentNilRemoves() async throws {
        let world = await WP0008World.make()
        let parent = await world.seedReminder("WP8 Hauptaufgabe")
        let child = await world.seedReminder("WP8 Teilaufgabe")
        try await world.refresh()

        try await world.ops.setParent(.apple(child.key), parent: .apple(parent.key))
        var snapshot = try await world.refresh()
        let childID = try #require(WP0008World.item(titled: "WP8 Teilaufgabe", in: snapshot)?.id)
        let parentID = try #require(WP0008World.item(titled: "WP8 Hauptaufgabe", in: snapshot)?.id)
        #expect(WP0008World.item(childID, in: snapshot)?.parent == parentID)

        try await world.ops.setParent(childID, parent: nil)
        snapshot = try await world.refresh()
        #expect(WP0008World.item(childID, in: snapshot)?.parent == nil)
        #expect(WP0008World.item(parentID, in: snapshot)?.children.isEmpty == true)
    }

    @Test("setParent mit Termin als Eltern- oder Unteraufgabe: Fehler, nichts geändert")
    func setParentRequiresReminders() async throws {
        let world = await WP0008World.make()
        let event = await world.seedEvent("WP8 Termin", T.dec(8, 9), T.dec(8, 10))
        let reminder = await world.seedReminder("WP8 Aufgabe")
        try await world.refresh()
        let before = try await world.state()

        let eventAsParent = await wp0008Error {
            try await world.ops.setParent(.apple(reminder.key), parent: .apple(event.key))
        }
        let eventAsChild = await wp0008Error {
            try await world.ops.setParent(.apple(event.key), parent: .apple(reminder.key))
        }

        #expect(eventAsParent != nil)
        #expect(eventAsParent?.wp0008IsNotImplemented != true)
        #expect(eventAsChild != nil)
        #expect(eventAsChild?.wp0008IsNotImplemented != true)
        #expect(try await world.state() == before)
    }

    // MARK: Fall 17 — Hierarchie-Zyklus

    @Test("Hierarchie: Selbstbezug, direkter und längerer Zyklus → invalidInput, nichts geändert")
    func hierarchyCycleRejected() async throws {
        let world = await WP0008World.make()
        let a = try await world.record(await world.seedReminder("WP8 A").key)
        let b = try await world.record(await world.seedReminder("WP8 B").key)
        let c = try await world.record(await world.seedReminder("WP8 C").key)
        try await world.ops.setParent(.record(b.id), parent: .record(a.id))
        try await world.ops.setParent(.record(c.id), parent: .record(b.id))
        try await world.refresh()
        let before = try await world.state()

        let selfParent = await wp0008Error { try await world.ops.setParent(.record(a.id), parent: .record(a.id)) }
        let direct = await wp0008Error { try await world.ops.setParent(.record(a.id), parent: .record(b.id)) }
        let longer = await wp0008Error { try await world.ops.setParent(.record(a.id), parent: .record(c.id)) }

        #expect(selfParent?.wp0008IsInvalidInput == true, "erhalten: \(String(describing: selfParent))")
        #expect(direct?.wp0008IsInvalidInput == true, "erhalten: \(String(describing: direct))")
        #expect(longer?.wp0008IsInvalidInput == true, "erhalten: \(String(describing: longer))")
        #expect(try await world.state() == before)
        let snapshot = try await world.refresh()
        #expect(WP0008World.item(.record(a.id), in: snapshot)?.parent == nil)
    }

    // MARK: Fall 16 — Abhängigkeit

    @Test("Abhängigkeit: geblockt mit Grund; manuell begonnen → «In Arbeit», Hinweis bleibt; ohne Doppel; lösen")
    func dependencyBlocksAndManualStart() async throws {
        let world = await WP0008World.make()
        let blocked = await world.seedReminder("WP8 Auswertung")
        let prerequisite = await world.seedReminder("WP8 Daten erheben")
        try await world.refresh()

        try await world.ops.setDependency(blocked: .apple(blocked.key), prerequisite: .apple(prerequisite.key), present: true)
        var snapshot = try await world.refresh()
        let blockedID = try #require(WP0008World.item(titled: "WP8 Auswertung", in: snapshot)?.id)
        let prerequisiteID = try #require(WP0008World.item(titled: "WP8 Daten erheben", in: snapshot)?.id)
        var item = try #require(WP0008World.item(blockedID, in: snapshot))
        #expect(item.kanban == .blocked)
        #expect(item.blockers == [Blocker(prerequisite: prerequisiteID, title: "WP8 Daten erheben")])

        try await world.ops.setDependency(blocked: blockedID, prerequisite: prerequisiteID, present: true)
        #expect(try await world.store.all(Dependency.self).count == 1, "wiederholt ohne Doppel")

        let start = T.dec(7, 11)
        world.clock.set(start)
        try await world.ops.startManually(blockedID)
        snapshot = try await world.refresh()
        item = try #require(WP0008World.item(blockedID, in: snapshot))
        #expect(item.kanban == .inProgress)
        #expect(item.blockers.map(\.prerequisite) == [prerequisiteID], "der Hinweis bleibt sichtbar")
        let recordID = try #require(blockedID.wp0008RecordID)
        #expect(try await world.itemRecord(recordID)?.startedAt == start)

        try await world.ops.setDependency(blocked: blockedID, prerequisite: prerequisiteID, present: false)
        #expect(try await world.store.all(Dependency.self).isEmpty)
        snapshot = try await world.refresh()
        item = try #require(WP0008World.item(blockedID, in: snapshot))
        #expect(item.blockers.isEmpty)
        #expect(item.kanban == .inProgress)
        #expect(await world.apple.writeCount() == 0)
    }

    @Test("Abhängigkeit: Selbstbezug, direkter und längerer Zyklus → invalidInput, nichts geändert")
    func dependencyCycleRejected() async throws {
        let world = await WP0008World.make()
        let a = try await world.record(await world.seedReminder("WP8 Schritt A").key)
        let b = try await world.record(await world.seedReminder("WP8 Schritt B").key)
        let c = try await world.record(await world.seedReminder("WP8 Schritt C").key)
        try await world.ops.setDependency(blocked: .record(a.id), prerequisite: .record(b.id), present: true)
        try await world.ops.setDependency(blocked: .record(b.id), prerequisite: .record(c.id), present: true)
        try await world.refresh()
        let before = try await world.state()

        let selfDependency = await wp0008Error {
            try await world.ops.setDependency(blocked: .record(a.id), prerequisite: .record(a.id), present: true)
        }
        let direct = await wp0008Error {
            try await world.ops.setDependency(blocked: .record(b.id), prerequisite: .record(a.id), present: true)
        }
        let longer = await wp0008Error {
            try await world.ops.setDependency(blocked: .record(c.id), prerequisite: .record(a.id), present: true)
        }

        #expect(selfDependency?.wp0008IsInvalidInput == true, "erhalten: \(String(describing: selfDependency))")
        #expect(direct?.wp0008IsInvalidInput == true, "erhalten: \(String(describing: direct))")
        #expect(longer?.wp0008IsInvalidInput == true, "erhalten: \(String(describing: longer))")
        #expect(try await world.state() == before)
    }

    @Test("startManually setzt startedAt nur, wenn leer")
    func startManuallyOnlyOnce() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedReminder("WP8 Lesen")
        try await world.refresh()

        let first = T.dec(7, 9, 30)
        world.clock.set(first)
        try await world.ops.startManually(.apple(seeded.key))
        var snapshot = try await world.refresh()
        let id = try #require(WP0008World.item(titled: "WP8 Lesen", in: snapshot)?.id)
        #expect(WP0008World.item(id, in: snapshot)?.kanban == .inProgress)
        let recordID = try #require(id.wp0008RecordID)
        #expect(try await world.itemRecord(recordID)?.startedAt == first)

        world.clock.set(T.dec(7, 15))
        try await world.ops.startManually(id)
        #expect(try await world.itemRecord(recordID)?.startedAt == first)
        snapshot = try await world.refresh()
        #expect(WP0008World.item(id, in: snapshot)?.kanban == .inProgress)
        #expect(await world.apple.writeCount() == 0)
    }

    // MARK: Fall 14 (P1, L13) — Frist an vorhandenem Kalendertermin

    @Test("setDeadline auf vorhandenen Kalendertermin: genau dieser Eintrag, keine Erinnerung, kein zweiter Termin")
    func deadlineOnExistingEvent() async throws {
        let world = await WP0008World.make()
        let event = await world.seedEvent("WP8 Projektabgabe Seminar", T.dec(11, 12), T.dec(11, 13))
        let task = await world.seedReminder("WP8 Kapitel 3 überarbeiten", due: T.dueDay(10))
        try await world.refresh()
        let eventsBefore = await world.apple.storedEvents()
        let remindersBefore = await world.apple.storedReminders()

        try await world.ops.setDeadline(task: .apple(task.key), deadline: .apple(event.key))

        #expect(await world.apple.writeCount() == 0)
        #expect(await world.apple.storedEvents() == eventsBefore)
        #expect(await world.apple.storedReminders() == remindersBefore)
        var snapshot = try await world.refresh()
        let eventItem = try #require(WP0008World.item(titled: "WP8 Projektabgabe Seminar", in: snapshot))
        let taskItem = try #require(WP0008World.item(titled: "WP8 Kapitel 3 überarbeiten", in: snapshot))
        #expect(eventItem.event?.key.localID == event.key.localID, "derselbe Kalendereintrag")
        #expect(eventItem.isDeadline)
        #expect(eventItem.deadlineMembers == [taskItem.id])
        #expect(taskItem.deadline == eventItem.id)
        #expect(snapshot.items.filter { $0.entity == .event }.count == 1)

        try await world.ops.setDeadline(task: taskItem.id, deadline: nil)
        snapshot = try await world.refresh()
        #expect(WP0008World.item(taskItem.id, in: snapshot)?.deadline == nil)
        #expect(WP0008World.item(eventItem.id, in: snapshot)?.deadlineMembers.isEmpty == true)
        #expect(await world.apple.writeCount() == 0)
    }

    @Test("setDeadline auf vorhandene Erinnerung markiert sie als Frist, ohne neue Erinnerung")
    func deadlineOnExistingReminder() async throws {
        let world = await WP0008World.make()
        let deadline = await world.seedReminder("WP8 Gemeinsame Abgabe", due: T.dueAt(11, 12))
        let task = await world.seedReminder("WP8 Teil 1")
        try await world.refresh()

        try await world.ops.setDeadline(task: .apple(task.key), deadline: .apple(deadline.key))

        #expect(await world.apple.storedReminders().count == 2)
        #expect(await world.apple.writeCount() == 0)
        let snapshot = try await world.refresh()
        let deadlineItem = try #require(WP0008World.item(titled: "WP8 Gemeinsame Abgabe", in: snapshot))
        let taskItem = try #require(WP0008World.item(titled: "WP8 Teil 1", in: snapshot))
        #expect(deadlineItem.isDeadline)
        #expect(taskItem.deadline == deadlineItem.id)
    }

    @Test("setDeadline auf eine andere Frist ersetzt die bisherige: genau eine Frist je Aufgabe")
    func deadlineReplaced() async throws {
        let world = await WP0008World.make()
        let first = await world.seedReminder("WP8 Frist alt", due: T.dueDay(11))
        let second = await world.seedReminder("WP8 Frist neu", due: T.dueDay(14))
        let task = await world.seedReminder("WP8 Aufgabe mit Frist")
        try await world.refresh()

        try await world.ops.setDeadline(task: .apple(task.key), deadline: .apple(first.key))
        try await world.ops.setDeadline(task: .apple(task.key), deadline: .apple(second.key))

        #expect(try await world.store.all(DeadlineLink.self).count == 1)
        let snapshot = try await world.refresh()
        let secondItem = try #require(WP0008World.item(titled: "WP8 Frist neu", in: snapshot))
        let firstItem = try #require(WP0008World.item(titled: "WP8 Frist alt", in: snapshot))
        let taskItem = try #require(WP0008World.item(titled: "WP8 Aufgabe mit Frist", in: snapshot))
        #expect(taskItem.deadline == secondItem.id)
        #expect(firstItem.deadlineMembers.isEmpty)
    }

    @Test("markDeadline setzt und entfernt das Fristkennzeichen ohne Apple-Schreibung")
    func markDeadlineFlag() async throws {
        let world = await WP0008World.make()
        let seeded = await world.seedReminder("WP8 Anmeldeschluss", due: T.dueDay(14))
        try await world.refresh()

        try await world.ops.markDeadline(.apple(seeded.key), true)
        var snapshot = try await world.refresh()
        let item = try #require(WP0008World.item(titled: "WP8 Anmeldeschluss", in: snapshot))
        #expect(item.isDeadline)

        try await world.ops.markDeadline(item.id, false)
        snapshot = try await world.refresh()
        #expect(WP0008World.item(item.id, in: snapshot)?.isDeadline == false)
        #expect(await world.apple.writeCount() == 0)
    }

    // MARK: Fall 25 — Abhaken überall sichtbar

    @Test("setCompleted: in Apple erledigt, in beiden Bereichen, im Kanban und in der Checkliste; wieder öffnen")
    func completionVisibleEverywhere() async throws {
        let world = await WP0008World.make()
        let areaOne = try await world.seedArea("WP8 Datenbanken", id: WP0008IDs.fixed(60))
        let areaTwo = try await world.seedArea("WP8 Uni", id: WP0008IDs.fixed(61))
        let seeded = await world.seedReminder("WP8 Normalformen üben", due: T.dueDay(9))
        let blockEvent = await world.seedEvent("WP8 Lernblock", T.dec(8, 13), T.dec(8, 15))
        let task = try await world.record(seeded.key)
        var block = try await world.record(blockEvent.key)
        block.isWorkBlock = true
        try await world.put([
            block,
            AreaAssignment(id: WP0008IDs.fixed(62), areaID: areaOne.id, itemID: task.id),
            AreaAssignment(id: WP0008IDs.fixed(63), areaID: areaTwo.id, itemID: task.id),
            BlockTask(id: WP0008IDs.fixed(64), blockItemID: block.id, taskItemID: task.id, sortIndex: 0),
        ])
        try await world.refresh()

        try await world.ops.setCompleted(.record(task.id), true)

        let stored = await world.apple.storedReminders().first { $0.key.localID == seeded.key.localID }
        #expect(stored?.isCompleted == true)
        var snapshot = try await world.refresh()
        let taskID = PlanItemID.record(task.id)
        #expect(WP0008World.item(taskID, in: snapshot)?.kanban == .done)
        #expect(Projections.kanban(areaIDs: [areaOne.id], in: snapshot).done.map(\.id) == [taskID])
        #expect(Projections.kanban(areaIDs: [areaTwo.id], in: snapshot).done.map(\.id) == [taskID])
        #expect(Projections.kanban(areaIDs: [areaOne.id, areaTwo.id], in: snapshot).done.map(\.id) == [taskID])
        #expect(Projections.overview(areaIDs: [areaOne.id], in: snapshot).openTaskCount == 0)
        #expect(Projections.overview(areaIDs: [areaTwo.id], in: snapshot).openTaskCount == 0)
        #expect(WP0008World.item(.record(block.id), in: snapshot)?.progress == ItemProgress(done: 1, total: 1))

        try await world.ops.setCompleted(taskID, false)
        let reopened = await world.apple.storedReminders().first { $0.key.localID == seeded.key.localID }
        #expect(reopened?.isCompleted == false)
        snapshot = try await world.refresh()
        #expect(WP0008World.item(taskID, in: snapshot)?.kanban == .open)
        #expect(Projections.overview(areaIDs: [areaOne.id], in: snapshot).openTaskCount == 1)
    }
}
