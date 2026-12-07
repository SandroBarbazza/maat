import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

/// Die Texte werden über ihre Bestandteile geprüft (Titel, Schlüsselwörter, Zahlen), nicht als ganze Sätze.
/// Zeitpunkte werden formatunabhängig geprüft: Zwei sonst gleiche Fälle mit verschiedener Zeit
/// müssen verschiedene Texte ergeben.
@Suite("WP_0015 RescheduleModel: Texte zu Konflikten, Hinweisen und Ursachen", .timeLimit(.minutes(1)))
@MainActor
struct WP0015TextTests {
    private static func makeModel() -> (RescheduleModel, WP0015Harness) {
        let harness = WP0015Harness.forPlan(WP0015Fixtures.chainPlan())
        return (harness.model, harness)
    }

    private static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // Fall 8

    @Test("Überschneidung mit festem Termin: Titel und Hinweis «fester Kalender, wird nicht verschoben» (P5)")
    func overlapFixedNamesTitleAndHint() {
        let (model, _) = Self.makeModel()
        let text = model.conflictText(.overlap(title: "Vorlesung", interval: WP0015Fixtures.interval(hour: 10), isFixed: true))
        #expect(text.contains("Vorlesung"))
        #expect(text.lowercased().contains("fester kalender"))
        #expect(text.lowercased().contains("nicht verschoben"))
    }

    @Test("Überschneidung mit beweglichem Termin: Titel, ohne Hinweis auf festen Kalender")
    func overlapMovableNamesTitleWithoutFixedHint() {
        let (model, _) = Self.makeModel()
        let text = model.conflictText(.overlap(title: "Lerngruppe", interval: WP0015Fixtures.interval(hour: 10), isFixed: false))
        #expect(text.contains("Lerngruppe"))
        #expect(!text.lowercased().contains("fester kalender"))
    }

    @Test("Überschneidung nennt die Zeit des betroffenen Eintrags (verschiedene Zeit, verschiedener Text)")
    func overlapNamesTime() {
        let (model, _) = Self.makeModel()
        for isFixed in [true, false] {
            let morning = model.conflictText(.overlap(title: "Lerngruppe", interval: WP0015Fixtures.interval(hour: 9), isFixed: isFixed))
            let afternoon = model.conflictText(.overlap(title: "Lerngruppe", interval: WP0015Fixtures.interval(hour: 14, minute: 30), isFixed: isFixed))
            #expect(morning != afternoon)
        }
    }

    @Test("Frist nennt Aufgabe und Fälligkeit")
    func deadlineNamesTaskAndDue() {
        let (model, _) = Self.makeModel()
        let early = model.conflictText(.deadline(taskTitle: "Übung 3", due: UIFixtures.date(2026, 12, 8, 17)))
        let late = model.conflictText(.deadline(taskTitle: "Übung 3", due: UIFixtures.date(2026, 12, 10, 9)))
        #expect(early.contains("Übung 3"))
        #expect(late.contains("Übung 3"))
        #expect(early != late)
    }

    @Test("Abhängigkeit nennt geblockte Aufgabe und Voraussetzung")
    func dependencyNamesBothTasks() {
        let (model, _) = Self.makeModel()
        let text = model.conflictText(.dependency(blockedTitle: "Übung 3", prerequisiteTitle: "Skript lesen"))
        #expect(text.contains("Übung 3"))
        #expect(text.contains("Skript lesen"))
    }

    @Test("Schreibgeschützt nennt Titel und «schreibgeschützt»")
    func readOnlyNamesTitle() {
        let (model, _) = Self.makeModel()
        let text = model.conflictText(.readOnly(title: "Vorlesung"))
        #expect(text.contains("Vorlesung"))
        #expect(text.lowercased().contains("schreibgeschützt"))
    }

    @Test("Kein Fenster nennt Titel und «kein freies Fenster gefunden»")
    func noSlotNamesTitle() {
        let (model, _) = Self.makeModel()
        let text = model.conflictText(.noSlot(title: "Lernblock"))
        #expect(text.contains("Lernblock"))
        #expect(text.lowercased().contains("kein freies fenster gefunden"))
    }

    @Test("Jede Art von Conflict ergibt einen nicht leeren Text, ohne Schreibaufruf")
    func everyConflictHasText() async {
        let (model, harness) = Self.makeModel()
        let conflicts: [Conflict] = [
            .overlap(title: "Vorlesung", interval: WP0015Fixtures.interval(hour: 10), isFixed: true),
            .overlap(title: "Lerngruppe", interval: WP0015Fixtures.interval(hour: 11), isFixed: false),
            .deadline(taskTitle: "Übung 3", due: UIFixtures.date(2026, 12, 9, 12)),
            .dependency(blockedTitle: "Übung 3", prerequisiteTitle: "Skript lesen"),
            .readOnly(title: "Vorlesung"),
            .noSlot(title: "Lernblock"),
        ]
        for conflict in conflicts {
            #expect(!Self.isBlank(model.conflictText(conflict)))
        }
        await settle()
        #expect(harness.rescheduling.calls.isEmpty)
    }

    // Fall 9

    @Test("Knapper Übergang nennt Nachbar und Minuten (P8)")
    func tightTransitionNamesNeighborAndMinutes() {
        let (model, _) = Self.makeModel()
        let seven = model.warningText(.tightTransition(neighborTitle: "Vorlesung", gapMinutes: 7))
        let three = model.warningText(.tightTransition(neighborTitle: "Vorlesung", gapMinutes: 3))
        #expect(seven.contains("Vorlesung"))
        #expect(seven.contains("7"))
        #expect(seven.lowercased().contains("min"))
        #expect(three.contains("Vorlesung"))
        #expect(three.contains("3"))
        #expect(seven != three)
    }

    @Test("Hinweis nach der Frist nennt Aufgabe und Fälligkeit")
    func afterDeadlineNamesTaskAndDue() {
        let (model, _) = Self.makeModel()
        let early = model.warningText(.afterDeadline(title: "Übung 3", due: UIFixtures.date(2026, 12, 8, 17)))
        let late = model.warningText(.afterDeadline(title: "Übung 3", due: UIFixtures.date(2026, 12, 10, 9)))
        #expect(early.contains("Übung 3"))
        #expect(late.contains("Übung 3"))
        #expect(early != late)
    }

    @Test("Hinweis vor der Voraussetzung nennt die Voraussetzung")
    func beforePrerequisiteNamesTitle() {
        let (model, _) = Self.makeModel()
        let text = model.warningText(.beforePrerequisite(title: "Skript lesen"))
        #expect(text.contains("Skript lesen"))
    }

    @Test("Jede Art von MoveWarning ergibt einen nicht leeren Text")
    func everyWarningHasText() {
        let (model, _) = Self.makeModel()
        let warnings: [MoveWarning] = [
            .tightTransition(neighborTitle: "Vorlesung", gapMinutes: 5),
            .afterDeadline(title: "Übung 3", due: UIFixtures.date(2026, 12, 9, 12)),
            .beforePrerequisite(title: "Skript lesen"),
            .outsideDayWindow,
        ]
        for warning in warnings {
            #expect(!Self.isBlank(model.warningText(warning)))
        }
    }

    // Fall 10

    @Test("causeText: gewünschte Verschiebung nennt «gewünscht»")
    func causeRequested() {
        let (model, _) = Self.makeModel()
        let text = model.causeText(.requested)
        #expect(text.lowercased().contains("gewünscht"))
        #expect(!text.lowercased().contains("verdrängt"))
    }

    @Test("causeText: verdrängte Änderung nennt «verdrängt durch» und den Titel")
    func causeDisplaced() {
        let (model, _) = Self.makeModel()
        let text = model.causeText(.displaced(byTitle: "Lerngruppe"))
        #expect(text.lowercased().contains("verdrängt durch"))
        #expect(text.contains("Lerngruppe"))
        let other = model.causeText(.displaced(byTitle: "Übung 3"))
        #expect(other.contains("Übung 3"))
        #expect(!other.contains("Lerngruppe"))
    }
}
