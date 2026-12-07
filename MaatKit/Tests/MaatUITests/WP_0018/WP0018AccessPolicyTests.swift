import Foundation
import Testing
import MaatCore
import MaatFakes
import MaatUI

@Suite("WP_0018 AccessPolicyModel", .timeLimit(.minutes(1)))
@MainActor
struct WP0018AccessPolicyTests {
    private struct Setup {
        let env: UITestEnvironment
        let model: AccessPolicyModel

        var policy: AccessPolicyDouble { env.policy }
    }

    /// Zwei Quellen im Planungsstand. Mit `storing` übernimmt das Double jede gesicherte Freigabe als gespeicherten Stand.
    private func makeSetup(
        stored: ModelAccessPolicy = AccessPolicyDouble.emptyPolicy,
        storing: Bool = true
    ) -> Setup {
        let env = UITestEnvironment(policy: AccessPolicyDouble(policy: stored))
        env.reading.snapshotValue = UIFixtures.snapshot(calendars: [
            UIFixtures.calendar("kal-a", title: "Vorlesungen", entity: .event),
            UIFixtures.calendar("liste-b", title: "Abgaben", entity: .reminder),
        ])
        if storing {
            let policy = env.policy
            policy.onCall { call in
                if case .setPolicy(let saved) = call {
                    policy.policyValue = saved
                }
            }
        }
        return Setup(env: env, model: AccessPolicyModel(environment: env.environment))
    }

    private func policy(_ calendars: Set<String>, _ actions: Set<ModelAction>) -> ModelAccessPolicy {
        ModelAccessPolicy(
            id: ModelAccessPolicy.singletonID,
            allowedCalendarIDs: calendars,
            allowedActions: actions,
            updatedAt: Date(timeIntervalSince1970: 0)
        )
    }

    // Fall 18

    @Test("Vorgabe: nichts freigegeben; load schreibt nichts und zeigt die Quellen")
    func defaultNothingApproved() async {
        let setup = makeSetup()
        await setup.model.load()

        #expect(setup.model.allowedCalendarIDs.isEmpty)
        #expect(setup.model.allowedActions.isEmpty)
        #expect(setup.model.errorMessage == nil)
        #expect(Set(setup.model.calendars.map(\.id)) == ["kal-a", "liste-b"])
        #expect(setup.policy.count(.policy) >= 1)
        #expect(setup.policy.count(.setPolicy) == 0)
    }

    @Test("load zeigt den gespeicherten Stand")
    func loadShowsStored() async {
        let setup = makeSetup(stored: policy(["kal-a"], [.readEvents, .proposeCreate]))
        await setup.model.load()

        #expect(setup.model.allowedCalendarIDs == ["kal-a"])
        #expect(setup.model.allowedActions == [.readEvents, .proposeCreate])
        #expect(setup.policy.count(.setPolicy) == 0)
    }

    @Test("setCalendar ruft setPolicy mit der neuen Menge; Aktionen bleiben; Anzeige gleich dem gespeicherten Stand")
    func setCalendarWritesNewSet() async {
        let setup = makeSetup(stored: policy([], [.readReminders]))
        await setup.model.load()

        await setup.model.setCalendar("kal-a", allowed: true)
        #expect(setup.policy.savedPolicies.count == 1)
        #expect(setup.policy.savedPolicies.last?.id == ModelAccessPolicy.singletonID)
        #expect(setup.policy.savedPolicies.last?.allowedCalendarIDs == ["kal-a"])
        #expect(setup.policy.savedPolicies.last?.allowedActions == [.readReminders])
        #expect(setup.model.allowedCalendarIDs == ["kal-a"])

        await setup.model.setCalendar("liste-b", allowed: true)
        #expect(setup.policy.savedPolicies.last?.allowedCalendarIDs == ["kal-a", "liste-b"])

        await setup.model.setCalendar("kal-a", allowed: false)
        #expect(setup.policy.savedPolicies.count == 3)
        #expect(setup.policy.savedPolicies.last?.allowedCalendarIDs == ["liste-b"])
        #expect(setup.policy.savedPolicies.last?.allowedActions == [.readReminders])

        #expect(setup.model.allowedCalendarIDs == setup.policy.policyValue.allowedCalendarIDs)
        #expect(setup.model.allowedActions == setup.policy.policyValue.allowedActions)
        #expect(setup.model.errorMessage == nil)
    }

    @Test("setAction ruft setPolicy mit der neuen Menge; Quellen bleiben; Anzeige gleich dem gespeicherten Stand")
    func setActionWritesNewSet() async {
        let setup = makeSetup(stored: policy(["liste-b"], []))
        await setup.model.load()

        await setup.model.setAction(.readReminders, allowed: true)
        #expect(setup.policy.savedPolicies.last?.allowedActions == [.readReminders])
        #expect(setup.policy.savedPolicies.last?.allowedCalendarIDs == ["liste-b"])
        #expect(setup.policy.savedPolicies.last?.id == ModelAccessPolicy.singletonID)

        await setup.model.setAction(.proposeCreate, allowed: true)
        #expect(setup.policy.savedPolicies.last?.allowedActions == [.readReminders, .proposeCreate])

        await setup.model.setAction(.readReminders, allowed: false)
        #expect(setup.policy.savedPolicies.count == 3)
        #expect(setup.policy.savedPolicies.last?.allowedActions == [.proposeCreate])

        #expect(setup.model.allowedActions == setup.policy.policyValue.allowedActions)
        #expect(setup.model.allowedCalendarIDs == setup.policy.policyValue.allowedCalendarIDs)
    }

    @Test("Fehler beim Sichern: Meldung, die Anzeige bleibt beim tatsächlichen Stand")
    func failureShowsActualState() async {
        let setup = makeSetup(stored: policy(["kal-a"], [.readEvents]), storing: false)
        await setup.model.load()
        setup.policy.fail(.setPolicy, with: MaatError.persistence("Speicher nicht verfügbar"))

        await setup.model.setCalendar("liste-b", allowed: true)
        #expect(setup.policy.count(.setPolicy) == 1)
        #expect(setup.model.errorMessage?.isEmpty == false)
        #expect(setup.model.allowedCalendarIDs == ["kal-a"])
        #expect(setup.model.allowedActions == [.readEvents])

        await setup.model.setAction(.proposeMove, allowed: true)
        #expect(setup.policy.count(.setPolicy) == 2)
        #expect(setup.model.errorMessage?.isEmpty == false)
        #expect(setup.model.allowedActions == [.readEvents])
        #expect(setup.model.allowedCalendarIDs == ["kal-a"])
    }

    @Test("actionTitle: für jede Aktion ein eigener, nicht leerer Titel; «Erinnerungen lesen» und «Anlegen vorschlagen» wie im Prüfpunkt K6")
    func actionTitles() {
        let setup = makeSetup()
        let titles = ModelAction.allCases.map { setup.model.actionTitle($0) }
        #expect(titles.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
        #expect(Set(titles).count == ModelAction.allCases.count)
        #expect(setup.model.actionTitle(.readReminders) == "Erinnerungen lesen")
        #expect(setup.model.actionTitle(.proposeCreate) == "Anlegen vorschlagen")
    }
}
