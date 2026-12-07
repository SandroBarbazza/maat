import Foundation
import MaatCore
import MaatFakes
import MaatUI

/// Synthetische Pläne für die Tests von WP_0015. Nur erfundene, generische Inhalte.
enum WP0015Fixtures {
    /// Zeitraum am 8. Dezember 2026 (Europe/Zurich).
    static func interval(day: Int = 8, hour: Int, minute: Int = 0, minutes: Int = 60) -> DateInterval {
        DateInterval(start: UIFixtures.date(2026, 12, day, hour, minute), duration: TimeInterval(minutes * 60))
    }

    /// Anfrage: ein Block wird auf 10:00–11:00 gezogen.
    static func request() -> MoveRequest {
        MoveRequest(moves: [
            BlockMove(
                item: .record(MaatID()),
                newStart: UIFixtures.date(2026, 12, 8, 10),
                newEnd: UIFixtures.date(2026, 12, 8, 11)
            ),
        ])
    }

    static func change(
        _ title: String,
        oldHour: Int,
        newHour: Int,
        cause: MoveCause = .requested,
        warnings: [MoveWarning] = []
    ) -> ProposedMove {
        ProposedMove(
            id: MaatID(),
            item: .record(MaatID()),
            title: title,
            old: interval(hour: oldHour),
            new: interval(hour: newHour),
            cause: cause,
            warnings: warnings
        )
    }

    /// Kette aus drei Änderungen: der gewünschte Block und zwei verdrängte eigene Blöcke.
    static func chainPlan(request: MoveRequest = request()) -> ReschedulePlan {
        ReschedulePlan(
            request: request,
            changes: [
                change("Lernblock", oldHour: 8, newHour: 10),
                change("Übung 3", oldHour: 10, newHour: 13, cause: .displaced(byTitle: "Lernblock")),
                change(
                    "Lerngruppe vorbereiten", oldHour: 13, newHour: 15,
                    cause: .displaced(byTitle: "Übung 3"),
                    warnings: [.tightTransition(neighborTitle: "Vorlesung", gapMinutes: 5)]
                ),
            ],
            conflicts: [
                .overlap(title: "Übung 3", interval: interval(hour: 10), isFixed: false),
            ]
        )
    }

    /// Plan ohne Änderungen, nur mit Konflikten.
    static func conflictOnlyPlan(request: MoveRequest = request()) -> ReschedulePlan {
        ReschedulePlan(
            request: request,
            changes: [],
            conflicts: [
                .overlap(title: "Vorlesung", interval: interval(hour: 10), isFixed: true),
                .noSlot(title: "Lernblock"),
            ]
        )
    }
}

/// Testumgebung aus Doubles, Navigation mit offenem Umplanungs-Sheet und dem Modell.
@MainActor
struct WP0015Harness {
    let world: UITestEnvironment
    let navigation: NavigationModel
    let model: RescheduleModel
    /// Das Sheet, das beim Erzeugen geöffnet wurde.
    let openSheet: SheetRequest

    var rescheduling: ReschedulingDouble { world.rescheduling }

    /// Modell für eine Verschiebeanfrage; `planned` ist die Antwort von `rescheduling.plan`.
    static func forRequest(_ request: MoveRequest, planned: ReschedulePlan?) -> WP0015Harness {
        let world = UITestEnvironment()
        world.rescheduling.planAnswer = planned
        let navigation = world.makeNavigation()
        let sheet = SheetRequest.reschedule(request)
        navigation.present(sheet)
        let model = RescheduleModel(request: request, environment: world.environment, navigation: navigation)
        return WP0015Harness(world: world, navigation: navigation, model: model, openSheet: sheet)
    }

    /// Modell für einen fertigen Plan.
    static func forPlan(_ plan: ReschedulePlan) -> WP0015Harness {
        let world = UITestEnvironment()
        let navigation = world.makeNavigation()
        let sheet = SheetRequest.plan(plan)
        navigation.present(sheet)
        let model = RescheduleModel(plan: plan, environment: world.environment, navigation: navigation)
        return WP0015Harness(world: world, navigation: navigation, model: model, openSheet: sheet)
    }

    /// Aufgezeichnete Aufrufe von `rescheduling.apply` in Reihenfolge.
    var applyCalls: [(plan: ReschedulePlan, selected: Set<MaatID>)] {
        rescheduling.calls.compactMap { call in
            if case .apply(let plan, let selected) = call {
                return (plan, selected)
            }
            return nil
        }
    }

    /// Wie oft `id` über alle `apply`-Aufrufe gesendet wurde.
    func timesSent(_ id: MaatID) -> Int {
        applyCalls.filter { $0.selected.contains(id) }.count
    }
}
