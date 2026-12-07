import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0006 — Hinweise und fachliche Konflikte von `RescheduleEngine.plan` (Frist, Abhängigkeit)
/// sowie Determinismus und IDs aus dem injizierten Generator.
@Suite("WP_0006 RescheduleEngine Hinweise")
struct WP0006RescheduleHintsTests {
    private typealias T = WP0006Time
    private typealias W = WP0006World

    private static func move(_ item: PlanItem, to start: Date) -> BlockMove {
        BlockMove(item: item.id, newStart: start)
    }

    // MARK: 12 Frist

    /// Arbeitsblock (bisher Dienstag 09:00–10:00) mit einer Aufgabe, die Dienstag 16:00 fällig ist.
    private static func ownDueScenario() -> (block: PlanItem, items: [PlanItem]) {
        var task = W.task("uebung3-loesen", "Übung 3 lösen", due: T.dec(8, 16))
        var block = W.event("uebung3", "Übung 3", T.dec(8, 9), T.dec(8, 10), workBlock: true)
        block.checklist = [task.id]
        task.blocks = [block.id]
        return (block, [block, task])
    }

    @Test("Frist: neues Ende nach der Fälligkeit einer Aufgabe → afterDeadline und Conflict.deadline")
    func afterOwnDue() throws {
        let scenario = Self.ownDueScenario()
        let plan = W.plan([Self.move(scenario.block, to: T.dec(8, 15, 30))], items: scenario.items)

        #expect(plan.changes.count == 1)
        let change = try #require(W.changes(for: scenario.block, in: plan).first)
        #expect(change.new == T.span(T.dec(8, 15, 30), T.dec(8, 16, 30)))
        #expect(change.cause == .requested)
        #expect(change.warnings.count == 1)
        #expect(W.afterDeadlineDues(change) == [T.dec(8, 16)])
        #expect(plan.conflicts == [.deadline(taskTitle: "Übung 3 lösen", due: T.dec(8, 16))])
    }

    @Test("Frist: Ende vor oder genau zur Fälligkeit → kein Hinweis, kein Konflikt")
    func beforeOrAtOwnDue() throws {
        let scenario = Self.ownDueScenario()
        for start in [T.dec(8, 14), T.dec(8, 15)] {
            let plan = W.plan([Self.move(scenario.block, to: start)], items: scenario.items)
            let change = try #require(W.changes(for: scenario.block, in: plan).first)
            #expect(W.afterDeadlineDues(change).isEmpty)
            #expect(!W.hasAnyDeadlineConflict(plan))
        }
    }

    @Test("Frist über eine verknüpfte gemeinsame Abgabefrist → afterDeadline und Conflict.deadline")
    func afterLinkedDeadline() throws {
        var deadline = W.task("abgabe-serie4", "Abgabe Serie 4", due: T.dec(8, 16), isDeadline: true)
        var task = W.task("uebung4-loesen", "Übung 4 lösen")
        var block = W.event("uebung4", "Übung 4", T.dec(8, 9), T.dec(8, 10), workBlock: true)
        task.deadline = deadline.id
        deadline.deadlineMembers = [task.id]
        block.checklist = [task.id]
        task.blocks = [block.id]
        let items = [block, task, deadline]

        let late = W.plan([Self.move(block, to: T.dec(8, 15, 30))], items: items)
        let change = try #require(W.changes(for: block, in: late).first)
        #expect(change.new == T.span(T.dec(8, 15, 30), T.dec(8, 16, 30)))
        #expect(W.afterDeadlineDues(change) == [T.dec(8, 16)])
        #expect(W.hasDeadlineConflict(late, due: T.dec(8, 16)))

        let early = W.plan([Self.move(block, to: T.dec(8, 14))], items: items)
        let earlyChange = try #require(W.changes(for: block, in: early).first)
        #expect(W.afterDeadlineDues(earlyChange).isEmpty)
        #expect(!W.hasAnyDeadlineConflict(early))
    }

    // MARK: 13 Abhängigkeit

    /// Voraussetzung «Übung 3» (offen) mit Blöcken Dienstag 07:00–08:00 und Mittwoch 14:00–15:00;
    /// «Übung 4» ist durch sie blockiert, ihr Block liegt bisher Donnerstag 09:00–10:00.
    private static func dependencyScenario() -> (block: PlanItem, items: [PlanItem]) {
        var prerequisite = W.task("uebung3", "Übung 3")
        var prerequisiteFirst = W.event("uebung3-block1", "Übung 3", T.dec(8, 7), T.dec(8, 8), workBlock: true)
        var prerequisiteLast = W.event("uebung3-block2", "Übung 3", T.dec(9, 14), T.dec(9, 15), workBlock: true)
        prerequisiteFirst.checklist = [prerequisite.id]
        prerequisiteLast.checklist = [prerequisite.id]
        prerequisite.blocks = [prerequisiteFirst.id, prerequisiteLast.id]

        var blocked = W.task("uebung4", "Übung 4")
        blocked.blockers = [Blocker(prerequisite: prerequisite.id, title: "Übung 3")]
        blocked.kanban = .blocked
        var block = W.event("uebung4-block", "Übung 4", T.dec(10, 9), T.dec(10, 10), workBlock: true)
        block.checklist = [blocked.id]
        blocked.blocks = [block.id]
        return (block, [prerequisiteFirst, prerequisiteLast, prerequisite, blocked, block])
    }

    @Test("Abhängigkeit: Block vor dem letzten Block der Voraussetzung → beforePrerequisite, Conflict.dependency, wählbar")
    func beforePrerequisite() throws {
        let scenario = Self.dependencyScenario()
        let plan = W.plan([Self.move(scenario.block, to: T.dec(8, 12))], items: scenario.items)

        #expect(plan.changes.count == 1)
        let change = try #require(W.changes(for: scenario.block, in: plan).first)
        #expect(change.new == T.span(T.dec(8, 12), T.dec(8, 13)))
        #expect(change.cause == .requested)
        #expect(change.warnings == [.beforePrerequisite(title: "Übung 3")])
        #expect(plan.conflicts == [.dependency(blockedTitle: "Übung 4", prerequisiteTitle: "Übung 3")])
    }

    @Test("Abhängigkeit: Beginn nach oder genau am Ende des letzten Blocks der Voraussetzung → kein Hinweis")
    func afterPrerequisite() throws {
        let scenario = Self.dependencyScenario()
        for start in [T.dec(9, 15, 10), T.dec(9, 15)] {
            let plan = W.plan([Self.move(scenario.block, to: start)], items: scenario.items)
            let change = try #require(W.changes(for: scenario.block, in: plan).first)
            #expect(change.new.start == start)
            #expect(!W.hasBeforePrerequisite(change))
            #expect(!W.hasAnyDependencyConflict(plan))
        }
    }

    // MARK: 15 Determinismus und IDs

    private static func chainItems() -> (request: [BlockMove], items: [PlanItem]) {
        let block = W.event("uebung3", "Übung 3", T.dec(9, 9), T.dec(9, 10), workBlock: true)
        let lecture = W.event("vorlesung", "Vorlesung", T.dec(8, 15), T.dec(8, 18), calendar: W.fixedCalendar)
        let group = W.event("lerngruppe", "Lerngruppe", T.dec(8, 14), T.dec(8, 15))
        let reading = W.event("lesen", "Lesen Kapitel 2", T.dec(8, 14, 10), T.dec(8, 15, 10))
        let other = W.event("uebung5", "Übung 5", T.dec(10, 9), T.dec(10, 10), workBlock: true)
        let request = [
            BlockMove(item: block.id, newStart: T.dec(8, 14)),
            BlockMove(item: other.id, newStart: T.dec(8, 16)),
        ]
        return (request, [reading, block, lecture, group, other])
    }

    @Test("Determinismus: gleiche Eingaben und gleicher ID-Generator ergeben denselben Plan")
    func deterministic() {
        let scenario = Self.chainItems()
        let first = W.plan(scenario.request, items: scenario.items, ids: SequentialIDGenerator())
        let second = W.plan(scenario.request, items: scenario.items, ids: SequentialIDGenerator())
        #expect(!first.changes.isEmpty)
        #expect(first == second)
    }

    @Test("Jeder Vorschlag erhält eine eigene ID aus ids")
    func idsFromGenerator() {
        let scenario = Self.chainItems()
        let ids = WP0006RecordingIDs()
        let plan = W.plan(scenario.request, items: scenario.items, ids: ids)
        #expect(plan.changes.count >= 4)
        let issued = Set(ids.all())
        #expect(plan.changes.allSatisfy { issued.contains($0.id) })
        #expect(Set(plan.changes.map(\.id)).count == plan.changes.count)
    }
}
