import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0012 AreaEditorModel: Name, Quellen, Ziele, Speichern und Entfernen", .timeLimit(.minutes(1)))
@MainActor
struct WP0012AreaEditorTests {
    @MainActor
    private struct Setup {
        let world: UITestEnvironment
        let model: AreaEditorModel
        let plan: WP0012AreaPlan

        init() {
            world = UITestEnvironment()
            plan = WP0012AreaPlan()
            world.reading.snapshotValue = plan.snapshot
            model = AreaEditorModel(areaID: plan.area.id, environment: world.environment)
        }

        /// Bildet die Wirkung von `setSource` im Lese-Double nach, damit ein erneutes Lesen den neuen Stand liefert.
        func mirrorSourceWrites() {
            let reading = world.reading
            world.writing.onCall { call in
                guard case .setSource(let calendarID, let entity, let areaID, let linked) = call else { return }
                var snapshot = reading.snapshotValue
                snapshot.areaSources.removeAll { $0.areaID == areaID && $0.calendarID == calendarID }
                if linked {
                    snapshot.areaSources.append(AreaSource(id: MaatID(), areaID: areaID, calendarID: calendarID, entity: entity))
                }
                reading.snapshotValue = snapshot
            }
        }
    }

    @Test("load: Name, Ziele und verknüpfte Quellen des Bereichs; nichts wird geschrieben")
    func loadTakesArea() async {
        let setup = Setup()
        await setup.model.load()
        #expect(setup.model.name == "Bereich Alpha")
        #expect(setup.model.targetListID == "liste-a")
        #expect(setup.model.targetCalendarID == nil)
        #expect(setup.model.linkedSourceIDs == ["kal-a", "liste-b"])
        #expect(setup.model.errorMessage == nil)
        #expect(setup.world.writing.calls.isEmpty)
    }

    @Test("load: calendars enthält nur Kalender, lists nur Listen; beschreibbare sind vorhanden")
    func loadSeparatesByEntity() async {
        let setup = Setup()
        await setup.model.load()
        #expect(setup.model.calendars.allSatisfy { $0.entity == .event })
        #expect(setup.model.lists.allSatisfy { $0.entity == .reminder })
        #expect(Set(setup.model.calendars.map(\.id)).isSuperset(of: ["kal-a", "kal-b"]))
        #expect(Set(setup.model.lists.map(\.id)).isSuperset(of: ["liste-a", "liste-b"]))
    }

    @Test("Ändern von Name und Zielen schreibt vor save() nichts")
    func editsDoNotWriteBeforeSave() async {
        let setup = Setup()
        await setup.model.load()
        setup.model.name = "Bereich Gamma"
        setup.model.targetListID = "liste-b"
        setup.model.targetCalendarID = "kal-a"
        await settle()
        #expect(setup.world.writing.calls.isEmpty)
    }

    @Test("save mit leerem Namen: kein Aufruf, Meldung, Rückgabe false")
    func saveWithEmptyName() async {
        let setup = Setup()
        await setup.model.load()
        setup.model.name = ""
        let saved = await setup.model.save()
        await settle()
        #expect(saved == false)
        #expect(setup.model.errorMessage?.isEmpty == false)
        #expect(setup.world.writing.calls.isEmpty)
    }

    @Test("save mit Namen: genau ein saveArea mit Name und Zielen; übrige Felder des Bereichs bleiben")
    func saveWritesNameAndTargets() async {
        let setup = Setup()
        await setup.model.load()
        setup.model.name = "Bereich Gamma"
        setup.model.targetListID = "liste-b"
        setup.model.targetCalendarID = "kal-a"
        let saved = await setup.model.save()
        await settle()
        var expected = setup.plan.area
        expected.name = "Bereich Gamma"
        expected.targetListID = "liste-b"
        expected.targetCalendarID = "kal-a"
        #expect(saved)
        #expect(setup.world.writing.calls == [.saveArea(expected)])
        #expect(setup.model.errorMessage == nil)
    }

    @Test("save ohne Zielliste: saveArea mit leerer Zielliste (Apple-Standard)")
    func saveClearsTarget() async {
        let setup = Setup()
        await setup.model.load()
        setup.model.targetListID = nil
        let saved = await setup.model.save()
        await settle()
        var expected = setup.plan.area
        expected.targetListID = nil
        #expect(saved)
        #expect(setup.world.writing.calls == [.saveArea(expected)])
    }

    @Test("save mit Fehler: Rückgabe false, Meldung")
    func saveFailure() async {
        let setup = Setup()
        await setup.model.load()
        setup.model.name = "Bereich Gamma"
        setup.world.writing.fail(.saveArea, with: DoubleError("Speichern abgelehnt"))
        let saved = await setup.model.save()
        #expect(saved == false)
        #expect(setup.model.errorMessage?.isEmpty == false)
    }

    @Test("setSource verknüpft eine Quelle: genau ein setSource(linked: true), danach verknüpft")
    func setSourceLinks() async {
        let setup = Setup()
        setup.mirrorSourceWrites()
        await setup.model.load()
        let list = setup.plan.calendar("liste-a")
        await setup.model.setSource(list, linked: true)
        await settle()
        #expect(setup.world.writing.calls == [
            .setSource(calendarID: "liste-a", entity: .reminder, areaID: setup.plan.area.id, linked: true),
        ])
        #expect(setup.model.linkedSourceIDs == ["kal-a", "liste-b", "liste-a"])
        #expect(setup.model.errorMessage == nil)
    }

    @Test("setSource löst eine Quelle: genau ein setSource(linked: false), kein Eintrag wird gelöscht")
    func setSourceUnlinks() async {
        let setup = Setup()
        setup.mirrorSourceWrites()
        await setup.model.load()
        let calendar = setup.plan.calendar("kal-a")
        await setup.model.setSource(calendar, linked: false)
        await settle()
        #expect(setup.world.writing.calls == [
            .setSource(calendarID: "kal-a", entity: .event, areaID: setup.plan.area.id, linked: false),
        ])
        #expect(setup.model.linkedSourceIDs == ["liste-b"])
    }

    @Test("setSource ohne Änderung des Verknüpfungsstands: kein Aufruf")
    func setSourceUnchanged() async {
        let setup = Setup()
        await setup.model.load()
        await setup.model.setSource(setup.plan.calendar("kal-a"), linked: true)
        await setup.model.setSource(setup.plan.calendar("kal-b"), linked: false)
        await settle()
        #expect(setup.world.writing.calls.isEmpty)
        #expect(setup.model.linkedSourceIDs == ["kal-a", "liste-b"])
    }

    @Test("setSource mit Fehler: Meldung, Verknüpfungen unverändert")
    func setSourceFailure() async {
        let setup = Setup()
        await setup.model.load()
        setup.world.writing.fail(.setSource, with: DoubleError("Speichern abgelehnt"))
        await setup.model.setSource(setup.plan.calendar("liste-a"), linked: true)
        #expect(setup.model.errorMessage?.isEmpty == false)
        #expect(setup.model.linkedSourceIDs == ["kal-a", "liste-b"])
    }

    @Test("remove ruft genau removeArea für diesen Bereich; kein Eintrag wird gelöscht")
    func removeCallsRemoveArea() async {
        let setup = Setup()
        await setup.model.load()
        let removed = await setup.model.remove()
        await settle()
        #expect(removed)
        #expect(setup.world.writing.calls == [.removeArea(setup.plan.area.id)])
    }

    @Test("remove mit Fehler: Rückgabe false, Meldung")
    func removeFailure() async {
        let setup = Setup()
        await setup.model.load()
        setup.world.writing.fail(.removeArea, with: DoubleError("Speichern abgelehnt"))
        let removed = await setup.model.remove()
        #expect(removed == false)
        #expect(setup.model.errorMessage?.isEmpty == false)
    }
}
