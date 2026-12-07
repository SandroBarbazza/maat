import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0021, Umfang Punkt 1: die reinen Regeln `JournalMerge.decide` (L33).
@Suite("WP_0021 JournalMerge-Regeln")
struct WP0021JournalMergeRuleTests {
    private typealias C = WP0021Core

    @Test("Gerätegebundene Arten sind genau accessPolicy, proposal, providerConfig, appSetting, conversation, chatMessage")
    func deviceLocalKinds() {
        #expect(JournalMerge.deviceLocalKinds == [.accessPolicy, .proposal, .providerConfig, .appSetting, .conversation, .chatMessage])
    }

    @Test("Ein fremder Eintrag zu einem lokal unbekannten Datensatz wird übernommen, ohne Konflikt")
    func unknownRecordIsApplied() {
        let local = [C.upsert(C.area(1, name: "Lokal"), device: C.deviceA, time: 1)]
        let remote = [C.upsert(C.area(2, name: "Fremd"), device: C.deviceB, time: 4)]
        let decision = JournalMerge.decide(local: local, remote: remote, localLogicalTime: 1)
        #expect(decision.apply == remote)
        #expect(decision.skipped == 0)
        #expect(decision.conflicts == 0)
        #expect(decision.logicalTime == 4)
    }

    @Test("Punkt 4: Bekannte Einträge (gleiche Geräte-ID, logische Zeit, Art und ID) werden übersprungen, auch mit anderer Folgenummer")
    func knownEntriesAreSkipped() {
        let own = C.upsert(C.area(1, name: "Lokal"), device: C.deviceA, time: 1, sequence: 1)
        let adopted = C.upsert(C.area(2, name: "Früher übernommen"), device: C.deviceB, time: 3, sequence: 2)
        let local = [own, adopted]
        let remote = [
            C.upsert(C.area(1, name: "Lokal"), device: C.deviceA, time: 1, sequence: 7),
            C.upsert(C.area(2, name: "Früher übernommen"), device: C.deviceB, time: 3, sequence: 1),
        ]
        let decision = JournalMerge.decide(local: local, remote: remote, localLogicalTime: 3)
        #expect(decision.apply.isEmpty)
        #expect(decision.skipped == 2)
        #expect(decision.conflicts == 0)
        #expect(decision.logicalTime == 3)
    }

    @Test("Punkt 2: Die höhere fremde logische Zeit gewinnt gegen eine lokale Änderung und zählt als Konflikt")
    func higherRemoteWins() {
        let local = [C.upsert(C.area(1, name: "Lokal"), device: C.deviceA, time: 2)]
        let remote = [C.upsert(C.area(1, name: "Fremd"), device: C.deviceB, time: 5)]
        let decision = JournalMerge.decide(local: local, remote: remote, localLogicalTime: 2)
        #expect(decision.apply == remote)
        #expect(decision.skipped == 0)
        #expect(decision.conflicts == 1)
        #expect(decision.logicalTime == 5)
    }

    @Test("Punkt 2: Eine fremde Änderung unter einer jüngeren lokalen wird übersprungen und zählt als Konflikt")
    func lowerRemoteLoses() {
        let local = [C.upsert(C.area(1, name: "Lokal"), device: C.deviceA, time: 6)]
        let remote = [C.upsert(C.area(1, name: "Fremd"), device: C.deviceB, time: 4)]
        let decision = JournalMerge.decide(local: local, remote: remote, localLogicalTime: 6)
        #expect(decision.apply.isEmpty)
        #expect(decision.skipped == 1)
        #expect(decision.conflicts == 1)
        #expect(decision.logicalTime == 6)
    }

    @Test("Punkt 2: Eine fremde Änderung zwischen zwei lokalen unterliegt der jüngeren lokalen")
    func youngestLocalCounts() {
        let local = [
            C.upsert(C.area(1, name: "Lokal angelegt"), device: C.deviceA, time: 2),
            C.upsert(C.area(1, name: "Lokal geändert"), device: C.deviceA, time: 6),
        ]
        let remote = [C.upsert(C.area(1, name: "Fremd"), device: C.deviceB, time: 4)]
        let decision = JournalMerge.decide(local: local, remote: remote, localLogicalTime: 6)
        #expect(decision.apply.isEmpty)
        #expect(decision.skipped == 1)
        #expect(decision.conflicts == 1)
    }

    @Test("Punkt 2: Gleichstand der logischen Zeit – die grössere Geräte-ID gewinnt; beide Fälle zählen als Konflikt")
    func tieBreak() {
        let localOnA = [C.upsert(C.area(1, name: "A"), device: C.deviceA, time: 3)]
        let remoteFromB = [C.upsert(C.area(1, name: "B"), device: C.deviceB, time: 3)]
        let onA = JournalMerge.decide(local: localOnA, remote: remoteFromB, localLogicalTime: 3)
        #expect(onA.apply == remoteFromB)
        #expect(onA.skipped == 0)
        #expect(onA.conflicts == 1)

        let onB = JournalMerge.decide(local: remoteFromB, remote: localOnA, localLogicalTime: 3)
        #expect(onB.apply.isEmpty)
        #expect(onB.skipped == 1)
        #expect(onB.conflicts == 1)
    }

    @Test("Punkt 3: Löschung gegen Änderung – der jüngere Eintrag gewinnt in beide Richtungen")
    func deleteVersusChange() {
        let target = C.area(1, name: "Ziel")
        let localUpsert = [C.upsert(target, device: C.deviceA, time: 3)]
        let laterDelete = [C.delete(.area, target.id, device: C.deviceB, time: 5)]
        #expect(JournalMerge.decide(local: localUpsert, remote: laterDelete, localLogicalTime: 3).apply == laterDelete)

        let earlierDelete = [C.delete(.area, target.id, device: C.deviceB, time: 2)]
        let lost = JournalMerge.decide(local: localUpsert, remote: earlierDelete, localLogicalTime: 3)
        #expect(lost.apply.isEmpty)
        #expect(lost.skipped == 1)

        let localDelete = [C.delete(.area, target.id, device: C.deviceA, time: 3)]
        let laterUpsert = [C.upsert(target, device: C.deviceB, time: 5)]
        #expect(JournalMerge.decide(local: localDelete, remote: laterUpsert, localLogicalTime: 3).apply == laterUpsert)

        let earlierUpsert = [C.upsert(target, device: C.deviceB, time: 2)]
        #expect(JournalMerge.decide(local: localDelete, remote: earlierUpsert, localLogicalTime: 3).apply.isEmpty)
    }

    @Test("Punkt 8: Gerätegebundene Arten werden nie übernommen und als übersprungen gezählt")
    func deviceLocalNeverApplied() {
        let remote = C.deviceLocalUpserts(device: C.deviceB, from: 10)
        let withoutLocal = JournalMerge.decide(local: [], remote: remote, localLogicalTime: 0)
        #expect(withoutLocal.apply.isEmpty)
        #expect(withoutLocal.skipped == remote.count)
        #expect(withoutLocal.conflicts == 0)

        let local = [C.upsert(C.policy(wide: false), device: C.deviceA, time: 1)]
        let remotePolicy = [
            C.upsert(C.policy(wide: true), device: C.deviceB, time: 40),
            C.delete(.accessPolicy, ModelAccessPolicy.singletonID, device: C.deviceB, time: 41),
        ]
        let withLocal = JournalMerge.decide(local: local, remote: remotePolicy, localLogicalTime: 1)
        #expect(withLocal.apply.isEmpty)
        #expect(withLocal.skipped == 2)
    }

    @Test("Punkte 5–7: Sitzungsdaten – nur anfügen; fremde Löschungen und Upserts vorhandener IDs wirken nicht")
    func sessionKindsAppendOnly() {
        let presentEvent = C.event(1, .start, minute: 0, device: C.deviceA)
        let presentSession = C.workSession(1)
        let local = [
            C.upsert(presentSession, device: C.deviceA, time: 1),
            C.upsert(presentEvent, device: C.deviceA, time: 2),
        ]
        let newEvent = C.upsert(C.event(2, .stop, minute: 30, device: C.deviceB), device: C.deviceB, time: 3)
        let newSession = C.upsert(C.workSession(2), device: C.deviceB, time: 4)
        var movedEvent = presentEvent
        movedEvent.at = C.base.addingTimeInterval(600)
        let remote = [
            newEvent,
            newSession,
            C.upsert(movedEvent, device: C.deviceB, time: 9),
            C.delete(.sessionEvent, presentEvent.id, device: C.deviceB, time: 10),
            C.delete(.workSession, presentSession.id, device: C.deviceB, time: 11),
        ]
        let decision = JournalMerge.decide(local: local, remote: remote, localLogicalTime: 2)
        #expect(C.sorted(decision.apply) == C.sorted([newEvent, newSession]))
        #expect(decision.logicalTime == 11)

        let onlyDeletes = [C.delete(.sessionEvent, C.id(7, group: 0xE0), device: C.deviceB, time: 3)]
        #expect(JournalMerge.decide(local: [], remote: onlyDeletes, localLogicalTime: 0).apply.isEmpty)
    }

    @Test("Punkt 10: Die neue logische Zeit ist das Maximum aus lokaler Zeit und allen fremden Zeiten, auch übersprungenen")
    func logicalTimeIsMaximum() {
        let local = [C.upsert(C.area(1, name: "Lokal"), device: C.deviceA, time: 7)]
        let skippedHigh = C.deviceLocalUpserts(device: C.deviceB, from: 35)
        let applied = C.upsert(C.area(2, name: "Fremd"), device: C.deviceB, time: 12)
        let decision = JournalMerge.decide(local: local, remote: skippedHigh + [applied], localLogicalTime: 7)
        #expect(decision.logicalTime == 40)
        #expect(decision.apply == [applied])

        let behind = JournalMerge.decide(local: local, remote: [applied], localLogicalTime: 99)
        #expect(behind.logicalTime == 99)
        #expect(JournalMerge.decide(local: local, remote: [], localLogicalTime: 7).logicalTime == 7)
        #expect(JournalMerge.decide(local: local, remote: [], localLogicalTime: 7).apply.isEmpty)
    }

    @Test("Punkt 2: Symmetrie – beide Seiten entscheiden jeden umstrittenen Datensatz für denselben Eintrag")
    func symmetry() {
        let journalA = [
            C.upsert(C.area(1, name: "A1"), device: C.deviceA, time: 1),
            C.upsert(C.area(2, name: "A2"), device: C.deviceA, time: 2),
            C.upsert(C.area(3, name: "A3"), device: C.deviceA, time: 3),
            C.delete(.area, C.id(4, group: 0xA0), device: C.deviceA, time: 4),
            C.upsert(C.earmark(5), device: C.deviceA, time: 5),
        ]
        let journalB = [
            C.upsert(C.area(1, name: "B1"), device: C.deviceB, time: 2),
            C.upsert(C.area(2, name: "B2"), device: C.deviceB, time: 2),
            C.upsert(C.area(3, name: "B3"), device: C.deviceB, time: 1),
            C.upsert(C.area(4, name: "B4"), device: C.deviceB, time: 6),
            C.upsert(C.earmark(6), device: C.deviceB, time: 3),
        ]
        let onA = JournalMerge.decide(local: journalA, remote: journalB, localLogicalTime: 5)
        let onB = JournalMerge.decide(local: journalB, remote: journalA, localLogicalTime: 6)

        // Gewinner je Datensatz: Bereich 1 → B (Zeit 2 > 1), Bereich 2 → B (Gleichstand, grössere Geräte-ID),
        // Bereich 3 → A (Zeit 3 > 1), Bereich 4 → B (Zeit 6 > 4); Vormerkungen sind unabhängig.
        #expect(C.sorted(onA.apply) == C.sorted([journalB[0], journalB[1], journalB[3], journalB[4]]))
        #expect(C.sorted(onB.apply) == C.sorted([journalA[2], journalA[4]]))
        #expect(onA.conflicts == 4)
        #expect(onB.conflicts == 4)
        #expect(onA.skipped == 1)
        #expect(onB.skipped == 3)
        #expect(onA.logicalTime == 6)
        #expect(onB.logicalTime == 6)

        let reversed = JournalMerge.decide(local: journalA, remote: journalB.reversed(), localLogicalTime: 5)
        #expect(C.sorted(reversed.apply) == C.sorted(onA.apply))
        #expect(reversed.skipped == onA.skipped)
        #expect(reversed.conflicts == onA.conflicts)
        #expect(JournalMerge.decide(local: journalA, remote: journalB, localLogicalTime: 5) == onA)
    }
}
