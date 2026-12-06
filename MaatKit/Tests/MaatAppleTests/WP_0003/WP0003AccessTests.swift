import Foundation
import Testing
import MaatCore
import MaatApple

/// v1/WP_0003, Verhalten 1–3: Zugriffsstand, Zugriffsanfrage, Sperre ohne Vollzugriff.
@Suite("WP_0003 Zugriff")
struct WP0003AccessTests {
    private static let allStates: [AccessState] = [.notDetermined, .denied, .restricted, .writeOnly, .fullAccess]
    private static let missingAccess: [AccessState] = [.notDetermined, .denied, .restricted, .writeOnly]

    // MARK: 1

    @Test("accessState gibt den Stand der Brücke je Art wieder", arguments: allStates)
    func accessStateMirrorsBridge(_ state: AccessState) async {
        let other: AccessState = state == .fullAccess ? .denied : .fullAccess
        for entity in AppleEntity.allCases {
            let bridge = WP0003World.bridge()
            let otherEntity: AppleEntity = entity == .event ? .reminder : .event
            bridge.setAuthorization(state, for: entity)
            bridge.setAuthorization(other, for: otherEntity)
            let adapter = WP0003World.adapter(bridge)

            #expect(await adapter.accessState(for: entity) == state)
            #expect(await adapter.accessState(for: otherEntity) == other)
            #expect(bridge.dataCalls.isEmpty)
        }
    }

    // MARK: 2

    @Test("requestAccess: gewährt ergibt Vollzugriff, danach reset", arguments: AppleEntity.allCases)
    func requestAccessGranted(_ entity: AppleEntity) async throws {
        let bridge = WP0003World.bridge()
        bridge.setAuthorization(.notDetermined, for: entity)
        bridge.scriptRequest(entity, outcome: .success(true), stateAfter: .fullAccess)
        let adapter = WP0003World.adapter(bridge)

        let state = try await adapter.requestAccess(for: entity)

        #expect(state == .fullAccess)
        let names = bridge.callNames
        let requestIndex = try #require(names.firstIndex(of: "requestFullAccess"))
        let resetIndex = try #require(names.lastIndex(of: "reset"))
        #expect(requestIndex < resetIndex)
        let requested = bridge.calls.compactMap { call -> AppleEntity? in
            if case let .requestFullAccess(value) = call { return value }
            return nil
        }
        #expect(requested == [entity])
    }

    @Test("requestAccess: verweigert ergibt den Stand der Brücke", arguments: [AccessState.denied, .restricted])
    func requestAccessDenied(_ after: AccessState) async throws {
        for entity in AppleEntity.allCases {
            let bridge = WP0003World.bridge()
            bridge.setAuthorization(.notDetermined, for: entity)
            bridge.scriptRequest(entity, outcome: .success(false), stateAfter: after)
            let adapter = WP0003World.adapter(bridge)

            let state = try await adapter.requestAccess(for: entity)

            #expect(state == after)
        }
    }

    @Test("requestAccess: Fehler der Brücke wird als MaatError gemeldet")
    func requestAccessFailureIsMaatError() async {
        let failures: [any Error] = [BridgeError.failed("Anfrage gescheitert"), WP0003ForeignError()]
        for entity in AppleEntity.allCases {
            for failure in failures {
                let bridge = WP0003World.bridge()
                bridge.setAuthorization(.notDetermined, for: entity)
                bridge.scriptRequest(entity, outcome: .failure(failure), stateAfter: .notDetermined)
                let adapter = WP0003World.adapter(bridge)

                await #expect(throws: MaatError.self) {
                    _ = try await adapter.requestAccess(for: entity)
                }
            }
        }
    }

    // MARK: 3

    @Test("Ohne Vollzugriff auf Termine: jeder Termin-Aufruf wirft accessDenied, kein Datenaufruf", arguments: missingAccess)
    func eventCallsDeniedWithoutFullAccess(_ state: AccessState) async {
        let bridge = WP0003World.bridge()
        bridge.setAuthorization(state, for: .event)
        bridge.setAuthorization(.fullAccess, for: .reminder)
        bridge.addEvents([WP0003World.rawEvent("evt-1")])
        bridge.setItemIDs(["evt-1"], externalID: "ext-1", entity: .event)
        let adapter = WP0003World.adapter(bridge)
        let denied = MaatError.accessDenied(.event)
        let key = WP0003World.eventKey("evt-1")
        var patch = EventPatch()
        patch.title = .set("Neu")
        let draft = EventDraft(
            calendarID: "cal-w", title: "Neu", start: wp0003Date("2026-05-04T08:00:00Z"),
            end: wp0003Date("2026-05-04T09:00:00Z"), isAllDay: false
        )
        let week = DateInterval(start: wp0003Date("2026-05-04T00:00:00Z"), duration: 7 * 86_400)

        await #expect(throws: denied) { _ = try await adapter.calendars(for: .event) }
        await #expect(throws: denied) { _ = try await adapter.defaultCalendarID(for: .event) }
        await #expect(throws: denied) { _ = try await adapter.events(in: week, calendarIDs: nil) }
        await #expect(throws: denied) { _ = try await adapter.event(for: key) }
        await #expect(throws: denied) { _ = try await adapter.keys(withExternalID: "ext-1", entity: .event) }
        await #expect(throws: denied) { _ = try await adapter.createEvent(draft) }
        await #expect(throws: denied) { _ = try await adapter.updateEvent(key, patch: patch, span: .thisOccurrence) }
        await #expect(throws: denied) { try await adapter.deleteEvent(key, span: .thisOccurrence) }

        #expect(bridge.dataCalls.isEmpty, "Datenaufrufe trotz fehlendem Zugriff: \(bridge.dataCalls.map(\.name))")
    }

    @Test("Ohne Vollzugriff auf Erinnerungen: jeder Erinnerungs-Aufruf wirft accessDenied, kein Datenaufruf", arguments: missingAccess)
    func reminderCallsDeniedWithoutFullAccess(_ state: AccessState) async {
        let bridge = WP0003World.bridge()
        bridge.setAuthorization(.fullAccess, for: .event)
        bridge.setAuthorization(state, for: .reminder)
        bridge.addReminders([WP0003World.rawReminder("rem-1")])
        bridge.setItemIDs(["rem-1"], externalID: "ext-r1", entity: .reminder)
        let adapter = WP0003World.adapter(bridge)
        let denied = MaatError.accessDenied(.reminder)
        let key = WP0003World.reminderKey("rem-1")
        var patch = ReminderPatch()
        patch.isCompleted = .set(true)
        let draft = ReminderDraft(calendarID: "list-w", title: "Neu", priority: 0)
        let query = ReminderQuery(calendarIDs: nil, includeIncomplete: true, completedSince: wp0003Date("2026-01-01T00:00:00Z"))

        await #expect(throws: denied) { _ = try await adapter.calendars(for: .reminder) }
        await #expect(throws: denied) { _ = try await adapter.defaultCalendarID(for: .reminder) }
        await #expect(throws: denied) { _ = try await adapter.reminders(query) }
        await #expect(throws: denied) { _ = try await adapter.reminder(for: key) }
        await #expect(throws: denied) { _ = try await adapter.keys(withExternalID: "ext-r1", entity: .reminder) }
        await #expect(throws: denied) { _ = try await adapter.createReminder(draft) }
        await #expect(throws: denied) { _ = try await adapter.updateReminder(key, patch: patch) }
        await #expect(throws: denied) { try await adapter.deleteReminder(key) }

        #expect(bridge.dataCalls.isEmpty, "Datenaufrufe trotz fehlendem Zugriff: \(bridge.dataCalls.map(\.name))")
    }
}
